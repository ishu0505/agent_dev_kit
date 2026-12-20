"""Entry point for the optional learning application."""

import os
import sys

sys.dont_write_bytecode = True

if __name__ == "__main__":
    if os.name != "posix" or not hasattr(os, "O_NOFOLLOW") or os.open not in os.supports_dir_fd:
        sys.exit("Learning tutor: This platform cannot enforce the read-only source boundary.")
    from tutor.cli import main

    sys.exit(main())
