# --- The kit's own install ----------------------------------------------------
# This repo uses the kit on itself: .agents/kit/, .agents/skills/ and .githooks/
# are copies of templates/. A fix made only in the copy is lost on the next
# upgrade and never ships, and a copy left behind after a version bump tests
# old code. Each mismatch names the template to edit.
drift=""
compare_tree() {  # compare_tree <template folder> <installed folder>
  # post-checkout is installed only in team repos (MAPS="beside").
  for template_file in $(cd "$KIT/$1" && find . -type f ! -name post-checkout | sed 's|^\./||'); do
    installed_file="$KIT/$2/$template_file"
    [ -f "$installed_file" ] && [ "$(cksum < "$KIT/$1/$template_file")" = "$(cksum < "$installed_file")" ] ||
      drift="$drift$2/$template_file (template: $1/$template_file)
"
  done
}
compare_tree templates/kit .agents/kit
compare_tree templates/skills .agents/skills
compare_tree templates/githooks .githooks
[ "$(cat "$KIT/VERSION")" = "$(cat "$KIT/.agents/kit/VERSION")" ] ||
  drift="${drift}.agents/kit/VERSION (kit: $(cat "$KIT/VERSION"), installed: $(cat "$KIT/.agents/kit/VERSION"))
"
[ -z "$drift" ] && ok "the kit's own install matches templates/ and VERSION" ||
  bad "the kit's own install matches templates/ and VERSION" "${drift}Fix: make each change in templates/, never in the installed copy, then run: sh install.sh ."
