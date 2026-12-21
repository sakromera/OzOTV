#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
    printf 'Usage: bash Tests/run_ui.sh [--tvos | --ios | --all] [--test <TestClass/testMethod>] [--result-dir <dir>]\n' >&2
    exit 2
}

platform=""
only_test=""
result_dir=/tmp/ozotv-xcresult
while (($#)); do
    case "$1" in
        --tvos|--ios|--all)
            [[ -z $platform || $platform == "$1" ]] || usage
            platform=$1 ;;
        --test) (($# >= 2)) || usage; only_test=$2; shift ;;
        --result-dir) (($# >= 2)) || usage; result_dir=$2; shift ;;
        *) usage ;;
    esac
    shift
done
platform=${platform:---tvos}
if [[ $platform == --all && -n $only_test ]]; then
    printf -- '--test cannot be combined with --all\n' >&2
    exit 2
fi

# Prints the UDID of the best eligible simulator: a Booted one if any, else the first preferred model.
find_simulator() {
    local runtime=$1 name_prefix=$2 preferred=$3 min_version=$4
    xcrun simctl list devices available -j | python3 -c '
import json, re, sys
runtime, prefix, preferred, min_ver_str = sys.argv[1:5]
def parse_version(text):
    return tuple(int(n) for n in re.findall(r"\d+", text))
min_version = parse_version(min_ver_str)
def runtime_version(key):
    return parse_version(key.rsplit(".", 1)[-1])
devices = json.load(sys.stdin)["devices"]
candidates = []
for key in sorted(devices, key=runtime_version, reverse=True):
    if not key.rsplit(".", 1)[-1].startswith(runtime + "-"):
        continue
    if runtime_version(key) < min_version:
        continue
    candidates += [d for d in devices[key] if d["name"].startswith(prefix)]
booted = [d for d in candidates if d["state"] == "Booted"]
preferred = [d for d in candidates if re.search(preferred, d["name"])]
for pool in (booted, preferred, candidates):
    if pool:
        print(pool[0]["udid"])
        break
' "$runtime" "$name_prefix" "$preferred" "$min_version"
}

run_suite() {
    local scheme=$1 target=$2 runtime=$3 name_prefix=$4 preferred=$5 min_version=$6
    local udid bundle="$result_dir/$scheme.xcresult" log status
    udid=$(find_simulator "$runtime" "$name_prefix" "$preferred" "$min_version")
    if [[ -z $udid ]]; then
        printf 'No available %s simulator found\n' "$name_prefix" >&2
        return 1
    fi

    local filter="$target"
    [[ -z $only_test ]] || filter="$target/$only_test"

    mkdir -p "$result_dir"
    rm -rf "$bundle"
    printf '== %s UI tests on %s (%s)\n' "$scheme" "$name_prefix" "$udid"

    log="$result_dir/$scheme.log"
    status=0
    xcodebuild test \
        -project "OzOTV Project.xcodeproj" \
        -scheme "$scheme" \
        -configuration Debug \
        -destination "id=$udid" \
        -only-testing:"$filter" \
        -resultBundlePath "$bundle" >"$log" 2>&1 || status=$?

    sed -nE \
        -e "s/^Test Case '-\[([^]]+)\]' passed \((.*)\)\.$/PASS  \1 (\2)/p" \
        -e "s/^Test Case '-\[([^]]+)\]' failed \((.*)\)\.$/FAIL  \1 (\2)/p" \
        -e '/: error: /p' \
        "$log"
    if ((status)); then
        grep -E '\*\* (TEST|BUILD) FAILED \*\*' "$log" || tail -n 20 "$log"
    fi
    printf '== %s exit code: %d (log: %s, result: %s)\n' "$scheme" "$status" "$log" "$bundle"
    return "$status"
}

run_tvos() { run_suite OzOTV OzOTVUITests tvOS "Apple TV" "Apple TV 4K" "26.0"; }
run_ios() { run_suite OzOTViOS OzOTViOSUITests iOS "iPhone" "iPhone .*Pro$" "18.0"; }

case $platform in
    --tvos) run_tvos ;;
    --ios) run_ios ;;
    --all)
        rc=0
        printf '== Pure-Swift tests\n'
        bash Tests/run.sh || rc=1
        run_tvos || rc=1
        run_ios || rc=1
        printf '== all exit code: %d\n' "$rc"
        exit "$rc" ;;
esac
