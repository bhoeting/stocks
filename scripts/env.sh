# Sourced by the other scripts. Prefers the Command Line Tools, which work even when Xcode is older
# than macOS. Set DEVELOPER_DIR to use another.
if [ -z "${DEVELOPER_DIR:-}" ] && [ -x /Library/Developer/CommandLineTools/usr/bin/swiftc ]; then
  export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi
flags=(-swift-version 6 -parse-as-library -target arm64-apple-macos15.0 -module-cache-path build/modules -j "$(sysctl -n hw.ncpu)")

# compile <name> <output> <flags and sources…>: rebuilds only the files that changed.
compile() {
  local name=$1 out=$2; shift 2
  local dir=build/$name; mkdir -p "$dir"
  local map="$dir/map.json" first=1 a base
  { echo '{"": {"swift-dependencies": "'"$dir"'/main.swiftdeps"}'
    for a in "$@"; do
      case $a in *.swift) base=$(basename "$a" .swift)
        echo ', "'"$a"'": {"object": "'"$dir/$base"'.o", "swift-dependencies": "'"$dir/$base"'.swiftdeps"}';; esac
    done; echo '}'; } > "$map"
  xcrun swiftc "${flags[@]}" -incremental -output-file-map "$map" -module-name "$name" "$@" -o "$out"
}
