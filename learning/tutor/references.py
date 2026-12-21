"""Human-selected, bounded public references with stable snapshot citations."""

import hashlib
import http.client
import ipaddress
import re
import socket
import ssl
from dataclasses import dataclass
from datetime import datetime, timezone
from html.parser import HTMLParser
from urllib.parse import urlsplit, urlunsplit

from .enrollment import TutorError

MAX_DOWNLOAD = 512 * 1024
MAX_EXCERPT = 16 * 1024
MAX_CONTEXT = 40 * 1024
MAX_SOURCES = 8


@dataclass(frozen=True)
class Reference:
    identifier: str
    kind: str
    locator: str
    first_line: int
    text: str
    digest: str
    origin_digest: str
    captured_at: str

    @property
    def last_line(self):
        return self.first_line + len(self.text.split("\n")) - 1

    @classmethod
    def create(cls, identifier, kind, locator, text, first_line=1, origin_digest=None, captured_at=None):
        if kind not in ("local", "web") or not text.strip() or len(text.encode("utf-8")) > MAX_EXCERPT:
            raise TutorError("Choose a nonempty source excerpt within the size limit.")
        if not isinstance(locator, str) or not locator or len(locator) > 2048:
            raise TutorError("Source location is too long or invalid.")
        if type(first_line) is not int or first_line < 1:
            raise TutorError("Invalid source line range.")
        digest = hashlib.sha256(text.encode("utf-8")).hexdigest()
        origin_digest = digest if origin_digest is None else origin_digest
        if not isinstance(origin_digest, str) or not re.fullmatch(r"[0-9a-f]{64}", origin_digest):
            raise TutorError("Invalid source version digest.")
        captured_at = datetime.now(timezone.utc).isoformat() if captured_at is None else captured_at
        if not isinstance(captured_at, str) or datetime.fromisoformat(captured_at).utcoffset() is None:
            raise TutorError("Invalid source capture time.")
        return cls(identifier, kind, locator, first_line, text, digest, origin_digest, captured_at)

    def record(self):
        return {"identifier": self.identifier, "kind": self.kind, "locator": self.locator, "first_line": self.first_line, "text": self.text, "digest": self.digest, "origin_digest": self.origin_digest, "captured_at": self.captured_at}

    @classmethod
    def restore(cls, record):
        if not isinstance(record, dict) or set(record) != {"identifier", "kind", "locator", "first_line", "text", "digest", "origin_digest", "captured_at"}:
            raise TutorError("Saved source record is invalid.")
        if not isinstance(record["identifier"], str) or not re.fullmatch(r"S[1-9][0-9]{0,8}", record["identifier"]):
            raise TutorError("Saved source identifier is invalid.")
        if not isinstance(record["text"], str):
            raise TutorError("Saved source text is invalid.")
        reference = cls.create(record["identifier"], record["kind"], record["locator"], record["text"], record["first_line"], record["origin_digest"], record["captured_at"])
        if reference.digest != record["digest"]:
            raise TutorError("Saved source digest does not match its snapshot.")
        return reference

    def context(self):
        return {"id": self.identifier, "type": self.kind, "location": self.locator, "digest": self.digest, "origin_digest": self.origin_digest, "captured_at": self.captured_at, "lines": [f"{number}: {line}" for number, line in enumerate(self.text.split("\n"), self.first_line)]}


def excerpt(text, first_line=1, last_line=None):
    """Select a bounded range; implicit ranges are explicitly truncated by line."""
    raw_lines = text.split("\n")
    lines = []
    for index, line in enumerate(raw_lines):
        if index < len(raw_lines) - 1 and line.endswith("\r"):
            line = line[:-1]
        lines.append(line)
    if lines and lines[-1] == "":
        lines.pop()
    if type(first_line) is not int or first_line < 1 or first_line > len(lines):
        raise TutorError("The requested first line is outside the source.")
    if last_line is not None and (type(last_line) is not int or last_line < first_line or last_line > len(lines)):
        raise TutorError("The requested last line is outside the source.")
    selected = []
    size = 0
    for line in lines[first_line - 1:last_line]:
        size += len(line.encode("utf-8")) + 1
        if size > MAX_EXCERPT:
            if last_line is not None:
                raise TutorError("The selected range is too large. Choose fewer lines.")
            break
        selected.append(line)
    if not selected:
        raise TutorError("No complete source line fits the excerpt limit.")
    return "\n".join(selected)


BLOCK_TAGS = frozenset({
    "address", "article", "aside", "blockquote", "br", "dd", "div", "dl", "dt",
    "fieldset", "figcaption", "figure", "footer", "h1", "h2", "h3", "h4", "h5",
    "h6", "header", "hr", "li", "main", "nav", "ol", "p", "pre", "section",
    "table", "tbody", "td", "tfoot", "th", "thead", "tr", "ul",
})
HIDDEN_TAGS = frozenset({"script", "style", "noscript", "template"})


class VisibleText(HTMLParser):
    """Extract readable HTML text; never execute or follow page content."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.hidden_tag = None
        self.hidden_depth = 0
        self.blocks = []
        self._current = []

    def _flush(self):
        if not self._current:
            return
        line = " ".join("".join(self._current).split())
        if line:
            self.blocks.append(line)
        self._current = []

    def handle_starttag(self, tag, attrs):
        lower = tag.lower()
        if self.hidden_tag is not None:
            if lower == self.hidden_tag:
                self.hidden_depth += 1
            return
        if lower in HIDDEN_TAGS:
            self._flush()
            self.hidden_tag = lower
            self.hidden_depth = 1
            return
        if lower in BLOCK_TAGS:
            self._flush()

    def handle_endtag(self, tag):
        lower = tag.lower()
        if self.hidden_tag is not None:
            if lower == self.hidden_tag:
                self.hidden_depth -= 1
                if self.hidden_depth <= 0:
                    self.hidden_tag = None
                    self.hidden_depth = 0
            return
        if lower in BLOCK_TAGS:
            self._flush()

    def handle_data(self, data):
        if self.hidden_tag is None:
            self._current.append(data)

    def text(self):
        self._flush()
        return "\n".join(self.blocks)


def looks_like_html(text, media=""):
    """Return True when the content type or leading markup indicates HTML."""
    if media in ("text/html", "application/xhtml+xml"):
        return True
    head = text.lstrip(" \t\r\n\ufeff")[:64].lower()
    return head.startswith("<!doctype html") or head.startswith("<html")


def html_to_clean_text(html_text):
    """Strip scripts, styles, and tags from HTML into clean, compact lines."""
    parser = VisibleText()
    parser.feed(html_text)
    parser.close()
    return parser.text()


def public_url(url):
    """Accept HTTPS text links only; route GitHub repo/file links to text endpoints."""
    if not isinstance(url, str) or len(url) > 2048 or any(ord(char) < 33 or ord(char) == 127 for char in url):
        raise TutorError("Enter a valid HTTPS URL without whitespace.")
    parsed = urlsplit(url)
    if parsed.scheme != "https" or not parsed.hostname or parsed.username is not None or parsed.password is not None or parsed.port not in (None, 443):
        raise TutorError("Only public HTTPS sources on port 443 are supported.")
    host = parsed.hostname.encode("idna").decode("ascii")
    parts = parsed.path.strip("/").split("/")
    if host == "github.com" and len(parts) >= 2 and all(re.fullmatch(r"[A-Za-z0-9_.-]+", part) and part not in (".", "..") for part in parts[:2]):
        if len(parts) == 2:
            return f"https://api.github.com/repos/{parts[0]}/{parts[1]}/readme", True
        if len(parts) >= 5 and parts[2] == "blob":
            path = "/".join([*parts[:2], *parts[3:]])
            return f"https://raw.githubusercontent.com/{path}", False
    authority = f"[{host}]" if ":" in host else host
    return urlunsplit(("https", authority, parsed.path or "/", parsed.query, "")), False


def public_addresses(host):
    """Resolve once, reject all non-public answers and return numeric addresses."""
    addresses = list(dict.fromkeys(info[4][0] for info in socket.getaddrinfo(host, 443, type=socket.SOCK_STREAM)))
    if not addresses:
        raise TutorError("The source hostname could not be resolved.")
    for address in addresses:
        parsed = ipaddress.ip_address(address)
        transition = isinstance(parsed, ipaddress.IPv6Address) and (parsed.is_site_local or parsed.sixtofour is not None or parsed.teredo is not None or parsed.ipv4_mapped is not None)
        if not parsed.is_global or parsed.is_multicast or parsed.is_reserved or transition:
            raise TutorError("Private, local, multicast and reserved network sources are not allowed.")
    return addresses


class PinnedHTTPSConnection(http.client.HTTPSConnection):
    """Connect only to a previously validated numeric address; verify TLS hostname."""

    def __init__(self, host, addresses):
        super().__init__(host, port=443, timeout=15, context=ssl.create_default_context())
        self.addresses = addresses

    def connect(self):
        for address in self.addresses:
            try:
                raw = socket.create_connection((address, 443), self.timeout)
            except OSError:
                continue
            try:
                self.sock = self._context.wrap_socket(raw, server_hostname=self.host)
                return
            except BaseException:
                raw.close()
                raise
        raise TutorError("Could not connect to a validated public address.")


def fetch_public_text(url, connection_factory=PinnedHTTPSConnection, resolver=public_addresses):
    """Fetch bounded public text without redirects, credentials or proxy use."""
    try:
        endpoint, readme = public_url(url)
        parsed = urlsplit(endpoint)
        connection = connection_factory(parsed.hostname, resolver(parsed.hostname))
        path = parsed.path or "/"
        if parsed.query:
            path += "?" + parsed.query
        accept = "application/vnd.github.raw+json" if readme else "text/plain, text/markdown, text/html"
        try:
            connection.request("GET", path, headers={"Accept": accept, "Accept-Encoding": "identity", "User-Agent": "agent-kit-learning"})
            response = connection.getresponse()
            if response.status != 200:
                raise TutorError(f"Source returned HTTP {response.status}. Supply the final public text URL directly.")
            encoding = response.getheader("Content-Encoding", "identity").lower()
            media = response.getheader("Content-Type", "").split(";", 1)[0].strip().lower()
            if encoding != "identity" or (
                not media.startswith("text/")
                and media != "application/xhtml+xml"
                and not (readme and media == "application/vnd.github.raw+json")
            ):
                raise TutorError("Only uncompressed UTF-8 text and HTML sources are supported.")
            body = response.read(MAX_DOWNLOAD + 1)
        finally:
            connection.close()
        if len(body) > MAX_DOWNLOAD:
            raise TutorError("Source exceeds the download limit. Choose a smaller public source.")
        text = body.decode("utf-8")
        if looks_like_html(text, media):
            text = html_to_clean_text(text)
        return text
    except (OSError, ValueError, UnicodeError, http.client.HTTPException) as error:
        raise TutorError("Could not fetch a public UTF-8 HTTPS source. Check the URL and network.") from None
