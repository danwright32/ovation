#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "shared Swift reader tests" 42

TARGET="scripts/lib/swift_code.py"
require_target "$TARGET"
harness_temp_dir WORK

exact() { printf '%s' "$1" > "$WORK/In.swift"; python3 "$TARGET" "$WORK/In.swift" | tr ' ' '.'; }
left() { printf '%s' "$1" > "$WORK/In.swift"; python3 "$TARGET" "$WORK/In.swift" | tr -d ' ' | tr '\n' '|'; }
code_left() { printf '%s' "$1" > "$WORK/In.swift"; python3 "$TARGET" --code-only "$WORK/In.swift" | tr -d ' ' | tr '\n' '|'; }

check "a line comment is blanked and every column before it stays" "$(exact 'a() // b()')" "a()......."
check "a block comment is blanked across its lines, and the lines stay" \
    "$(exact $'a() /* b()\nc() */ d()')" $'a().......\n.......d()'
check "a nested block comment ends where its outer one does" "$(left '/* a /* b */ c() */ d()')" "d()"
check "a block comment that never closes runs to the end of the file" "$(left $'a() /* b()\nc()')" "a()|"
check "a line comment mark inside a string is the string's" \
    "$(left 'let u = "https://x.y" // note')" 'letu="https://x.y"'
check "a block comment mark inside a string is the string's" \
    "$(left 'let s = "/* kept"; b() /* gone */')" 'lets="/*kept";b()'
check "a quote inside a comment opens no string" "$(left $'// it is "open\nb()')" "|b()"
check "an empty string is not the start of a multiline one" "$(left 'let e = "" // gone')" 'lete=""'
check "an escaped quote does not end its string" \
    "$(left 'let s = "a \" // kept" // gone')" 'lets="a\"//kept"'
check "a multiline string keeps the comment marks inside it" \
    "$(left $'let s = """\n// kept\n/* kept */\n"""\nb() // gone')" 'lets="""|//kept|/*kept*/|"""|b()'
check "a raw string ends only at its quote and hash" \
    "$(left 'let s = #"a \" // kept"# // gone')" 'lets=#"a\"//kept"#'
check "a raw string with two hashes holds a quote and one hash" \
    "$(left 'let s = ##"a "# // kept"## // gone')" 'lets=##"a"#//kept"##'
check "a raw multiline string keeps a quoted word and a comment mark" \
    "$(left $'let s = #"""\n"quoted" // kept\n"""# // gone')" 'lets=#"""|"quoted"//kept|"""#'
check "a raw string holding one quote mark is not the start of a multiline one" \
    "$(left $'let q = #"""#\nb() // gone')" 'letq=#"""#|b()'
check "nor is one holding a quoted word" \
    "$(left $'let q = ##""" kept"## // gone\nb() // gone')" 'letq=##"""kept"##|b()'
check "a string inside interpolated code does not end the string around it" \
    "$(left 'let s = "a \(f("//", g())) b" // gone')" 'lets="a\(f("//",g()))b"'
check "a comment inside interpolated code is a comment" "$(left 'let s = "a \(b /* gone */) d"')" 'lets="a\(b)d"'
check "a raw string interpolates only behind its hash" \
    "$(left 'let s = #"a \(kept) \#(f(")")) b"# // gone')" 'lets=#"a\(kept)\#(f(")"))b"#'
check "a regex holding a quote opens no string" \
    "$(left $'let r = /"[^"/]*"/ // gone\nb()')" 'letr=/"[^"/]*"/|b()'
check "an extended regex keeps a comment mark inside it" \
    "$(left 'let r = #/ "// kept" /# // gone')" 'letr=#/"//kept"/#'
check "a division is not a regex" "$(left 'let h = a / b / c // gone')" 'leth=a/b/c'
check "a division with no spaces is not a regex" \
    "$(left 'let h = w/2 + "x/y".count/2 // gone')" 'leth=w/2+"x/y".count/2'
check "the declaration of a division operator is not a regex" \
    "$(left 'static func /(l: M, r: Int) -> M { M(l.c / r) } // gone')" 'staticfunc/(l:M,r:Int)->M{M(l.c/r)}'
check "a division handed over as a function is not a regex" \
    "$(left 'let q = xs.reduce(1, /) / 2 // gone')" 'letq=xs.reduce(1,/)/2'
check "a hash that opens no string is code" "$(left $'#if DEBUG // gone\n#selector(a)')" '#ifDEBUG|#selector(a)'
check "a string that never closes ends with its line" \
    "$(left $'let s = "open // kept\nb() // gone')" 'lets="open//kept|b()'

check "code only blanks what a string says and keeps its quotes" \
    "$(code_left 'let s = "Date() // kept" // gone')" 'lets=""'
check "code only keeps code interpolated into a string" \
    "$(code_left 'let s = "say \(name.count) \"hi\"" // gone')" 'lets="(name.count)"'
check "code only blanks a multiline string and keeps its lines" \
    "$(code_left $'let s = """\nDate()\n"""\nb()')" 'lets="""||"""|b()'
check "code only blanks what a regex says" "$(code_left 'let r = /a"{b/; c()')" 'letr=//;c()'

literals() {
    printf '%s' "$1" > "$WORK/In.swift"
    python3 - "$WORK/In.swift" <<'PY'
import os
import sys
sys.path.insert(0, os.path.join("scripts", "lib"))
import swift_code
try:
    found = swift_code.string_literals(swift_code.read(sys.argv[1]))
except swift_code.Unclosed as unclosed:
    print("unclosed at %d" % unclosed.at)
else:
    print(";".join("%d:%s" % (opened, "|".join(piece for _, piece in pieces)) for opened, _, pieces in found))
PY
}
check "each string literal is given in pieces, split at an escape and at interpolated code" \
    "$(literals 't("col\(n("in"))our\tend", #"raw"#) // "gone"')" '10:in;2:col|our|end;27:raw'
check "a string literal that never closes is said, with where it opened" "$(literals $'a()\nlet s = "open')" "unclosed at 12"

mkdir -p "$WORK/from/Inner" "$WORK/to"
printf 'a() // gone\n' > "$WORK/from/One.swift"
printf 'let s = "kept" /* gone */\n' > "$WORK/from/Inner/Two.swift"
printf '// not Swift\n' > "$WORK/from/notes.txt"
check "a mirror says how many Swift files it wrote" "$(python3 "$TARGET" --mirror "$WORK/from" "$WORK/to")" "2"
check "a mirrored file is the file without its comments, at the same path" \
    "$(tr -d ' ' < "$WORK/to/Inner/Two.swift")" 'lets="kept"'
check "a mirror copies nothing that is not Swift" "$(find "$WORK/to" -type f | wc -l | tr -d ' ')" "2"
check "a mirror under code only blanks strings too" \
    "$(python3 "$TARGET" --code-only --mirror "$WORK/from" "$WORK/to" > /dev/null; tr -d ' ' < "$WORK/to/Inner/Two.swift")" 'lets=""'

check_exit "a mirror of a folder that is not there is exit 2, not a mirror of nothing" 2 python3 "$TARGET" --mirror "$WORK/absent" "$WORK/to"
check "a mirror that cannot list a folder inside is exit 2, not a mirror short of it" \
    "$(python3 - "$WORK/from" "$WORK/to" <<'PY'
import os
import sys
sys.path.insert(0, os.path.join("scripts", "lib"))
import swift_code
listed = os.scandir


def refuses_inner(path="."):
    if str(path).endswith("Inner"):
        raise PermissionError(13, "Permission denied", path)
    return listed(path)


os.scandir = refuses_inner
print(swift_code.main(["--mirror", sys.argv[1], sys.argv[2]]))
PY
)" "2"
check_exit "a file that is not there is exit 2, not an empty reading" 2 python3 "$TARGET" "$WORK/Absent.swift"
check_exit "no file named is exit 2" 2 python3 "$TARGET"

SHAPE="$(python3 - <<'PY'
import os
import sys
sys.path.insert(0, os.path.join("scripts", "lib"))
import swift_code
files = wrong = 0
for root in ("Ovation", "OvationTests", "OvationHostedTests"):
    for folder, _, names in os.walk(root):
        for name in names:
            if not name.endswith(".swift"):
                continue
            files += 1
            text = swift_code.read(os.path.join(folder, name))
            for reading in (swift_code.without_comments, swift_code.code_only):
                said = reading(text)
                same_shape = len(said) == len(text) and all(
                    (a == "\n") == (b == "\n") and (b == a or b == " ") for a, b in zip(text, said))
                if not same_shape:
                    wrong += 1
            once = swift_code.without_comments(text)
            if swift_code.without_comments(once) != once:
                wrong += 1
print("%s %d" % ("some" if files > 300 else "few", wrong))
PY
)"
check "every Swift file in the repository keeps each line and column, and has no comment left to take out a second time" "$SHAPE" "some 0"

UNCLOSED="$(python3 - <<'PY'
import os
import sys
sys.path.insert(0, os.path.join("scripts", "lib"))
import swift_code
unclosed = 0
for root in ("Ovation", "OvationTests", "OvationHostedTests"):
    for folder, _, names in os.walk(root):
        for name in names:
            if name.endswith(".swift"):
                try:
                    swift_code.string_literals(swift_code.read(os.path.join(folder, name)))
                except swift_code.Unclosed:
                    unclosed += 1
print(unclosed)
PY
)"
check "no Swift file in the repository holds a string the reader cannot close" "$UNCLOSED" "0"

harness_end
