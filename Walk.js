.pragma library

// One definition of the state-directory walk, shared by the scripts that write
// the marks, create the directories and list the records. A path check
// followed by a separate use leaves a window in which a same-user writer can
// swap that component for a symlink, and lstat only refuses a link at the
// *last* name, so a link at an earlier component is traversed by both the
// check and the use. The walk goes one relative component at a time from the
// directory just pinned, and after the last check "." is the kernel's own
// directory object for the vetted inode, so everything after it is relative to
// that.
//
// Re-lstat'ing ../$1 after entering is not enough either: if the swapped-in
// directory is itself named like the component, ../$1 inside it names that
// very directory and matches. What cannot be faked is the kernel's own answer
// to three questions — which entry did we look at, which inode did cd land in,
// and who is the parent of that inode. All three must agree with the pinned
// parent, and a symlink target has a different parent, so a redirect is
// refused no matter what it is named.
//
// The two variants are the same checks at two volumes. The scripts that set up
// the state directory and write marks speak up, because a refusal there means
// the plugin cannot work. The listing runs on every scan against a directory
// that is usually fine, so it fails quietly: its caller treats "not ours" as a
// normal answer and retries the setup walk.

// The loud walk: every refusal names the component and returns non-zero, so
// the caller can report it and stop.
var STEP = [
  "step() {",
  "  [ -e \"$1\" ] || { mkdir -- \"$1\" 2>/dev/null || true; }",
  "  [ -e \"$1\" ] || { echo \"muster: cannot create $1\" >&2; return 1; }",
  "  [ ! -L \"$1\" ] || { echo \"muster: $1 is a symlink; refusing\" >&2; return 1; }",
  "  pp=$(stat -c '%d:%i' . 2>/dev/null) || pp=\"\"",
  "  ee=$(stat -c '%d:%i' -- \"$1\" 2>/dev/null) || ee=\"\"",
  "  [ -n \"$pp\" ] && [ -n \"$ee\" ] || { echo \"muster: cannot stat $1\" >&2; return 1; }",
  "  cd -P -- \"$1\" 2>/dev/null || { echo \"muster: cannot enter $1\" >&2; return 1; }",
  "  [ -d . ] && [ -O . ] || { echo \"muster: $1 is not a directory owned by this user\" >&2; return 1; }",
  "  di=$(stat -c '%d:%i' . 2>/dev/null) || di=\"\"",
  "  dp=$(stat -c '%d:%i' .. 2>/dev/null) || dp=\"\"",
  "  [ \"$di\" = \"$ee\" ] || { echo \"muster: $1 changed while it was being used\" >&2; return 1; }",
  "  [ \"$dp\" = \"$pp\" ] || { echo \"muster: $1 led outside its parent; refusing\" >&2; return 1; }",
  "}"
].join("\n")

// The quiet walk: the same checks, no messages. A caller that lists the
// directory on every scan treats a component that is not ours as a normal
// "nothing to list" and lets the setup walk report the problem instead.
var STEP_SILENT = [
  "step() {",
  "  { [ -d \"$1\" ] && [ ! -L \"$1\" ] && [ -O \"$1\" ]; } || return 1",
  "  pp=$(stat -c '%d:%i' . 2>/dev/null) || return 1",
  "  ee=$(stat -c '%d:%i' -- \"$1\" 2>/dev/null) || return 1",
  "  cd -P -- \"$1\" 2>/dev/null || return 1",
  "  di=$(stat -c '%d:%i' . 2>/dev/null) || return 1",
  "  dp=$(stat -c '%d:%i' .. 2>/dev/null) || return 1",
  "  [ \"$di\" = \"$ee\" ] && [ \"$dp\" = \"$pp\" ]",
  "}"
].join("\n")
