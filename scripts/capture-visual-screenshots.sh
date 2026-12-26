#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUTPUT_ROOT="$ROOT/build/visual-screenshots"
DERIVED_DATA="$OUTPUT_ROOT/DerivedData"
ARTIFACT_ROOT="$OUTPUT_ROOT/artifacts"
EXPORT_ROOT="$OUTPUT_ROOT/exports"
RESULT_ROOT="$OUTPUT_ROOT/results"
LOG_ROOT="$OUTPUT_ROOT/logs"
CONFIGURATION="${CONFIGURATION:-Debug}"

if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

for command_name in xcodebuild xcrun python3 sips; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "error: required command not found: $command_name" >&2
        exit 1
    fi
done

DEVICE_UDID="${SIMULATOR_DEVICE:-}"
if [[ -z "$DEVICE_UDID" ]]; then
    DEVICE_UDID="$(python3 "$ROOT/scripts/select-ipad-simulator.py")"
fi
if [[ -z "$DEVICE_UDID" ]]; then
    echo "error: simulator selection returned an empty device UDID" >&2
    exit 1
fi

xcrun simctl boot "$DEVICE_UDID" >/dev/null 2>&1 || true
xcrun simctl bootstatus "$DEVICE_UDID" -b >/dev/null

set_reduce_transparency() {
    local value="$1"
    # iOS has used both names in different eras. The effective iOS key is the
    # historical EnhancedBackgroundContrastEnabled preference; writing both is
    # harmless on runtimes that expose only one and makes the capture intent
    # explicit rather than silently depending on a rename.
    xcrun simctl spawn "$DEVICE_UDID" defaults write \
        com.apple.Accessibility EnhancedBackgroundContrastEnabled -bool "$value" >/dev/null 2>&1 || true
    xcrun simctl spawn "$DEVICE_UDID" defaults write \
        com.apple.Accessibility ReduceTransparencyEnabled -bool "$value" >/dev/null 2>&1 || true
}

reset_simulator_state() {
    xcrun simctl ui "$DEVICE_UDID" appearance light >/dev/null 2>&1 || true
    xcrun simctl ui "$DEVICE_UDID" increase_contrast disabled >/dev/null 2>&1 || true
    xcrun simctl ui "$DEVICE_UDID" content_size large >/dev/null 2>&1 || true
    set_reduce_transparency NO
    xcrun simctl spawn "$DEVICE_UDID" defaults write \
        com.apple.Accessibility ReduceMotionEnabled -bool NO >/dev/null 2>&1 || true
}

run_xcodebuild() {
    if command -v lockf >/dev/null 2>&1; then
        lockf -k /tmp/homeos-xcodebuild.lock xcodebuild "$@"
    else
        xcodebuild "$@"
    fi
}

build_visual_tests() {
    local log_file="$LOG_ROOT/build-for-testing-xcodebuild.log"

    echo "building visual screenshot tests for simulator $DEVICE_UDID" >&2
    if ! run_xcodebuild \
        build-for-testing \
        -project "$ROOT/HOMEos.xcodeproj" \
        -scheme HOMEosVisualScreenshots \
        -configuration "$CONFIGURATION" \
        -destination "platform=iOS Simulator,id=$DEVICE_UDID" \
        -derivedDataPath "$DERIVED_DATA" \
        CODE_SIGNING_ALLOWED=NO \
        ENABLE_CODE_COVERAGE=NO \
        SWIFT_ENABLE_COVERAGE=NO \
        ARCHS="$(uname -m)" \
        ONLY_ACTIVE_ARCH=YES \
        >"$log_file" 2>&1; then
        echo "error: visual screenshot test build failed; see $log_file" >&2
        tail -n 100 "$log_file" >&2 || true
        return 1
    fi

    XCTESTRUN_FILE="$(python3 - "$DERIVED_DATA" <<'PY'
import sys
from pathlib import Path

products = Path(sys.argv[1]) / "Build" / "Products"
candidates = sorted(
    products.glob("HOMEosVisualScreenshots_*.xctestrun"),
    key=lambda path: path.stat().st_mtime_ns,
    reverse=True,
)
if not candidates:
    raise SystemExit(f"error: no HOMEosVisualScreenshots xctestrun file under {products}")
print(candidates[0])
PY
)"
    if [[ ! -f "$XCTESTRUN_FILE" ]]; then
        echo "error: visual screenshot xctestrun file is missing: $XCTESTRUN_FILE" >&2
        return 1
    fi
    echo "using test configuration $XCTESTRUN_FILE" >&2
}

organize_group_attachments() {
    local export_dir="$1"
    shift

    python3 - "$export_dir" "$ARTIFACT_ROOT" "$@" <<'PY'
import os
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

export_dir = Path(sys.argv[1])
artifact_root = Path(sys.argv[2])
specs = []
for raw_spec in sys.argv[3:]:
    parts = raw_spec.split("|")
    if len(parts) != 3:
        raise SystemExit(f"error: malformed capture spec: {raw_spec}")
    pass_name, test_method, expected_count = parts
    if not pass_name or not test_method or not expected_count.isdigit():
        raise SystemExit(f"error: malformed capture spec: {raw_spec}")
    specs.append((pass_name, test_method, int(expected_count)))

if not specs:
    raise SystemExit("error: no capture specs were provided to the attachment organizer")

manifest_path = export_dir / "manifest.json"
if not manifest_path.is_file():
    raise SystemExit(f"error: xcresult attachment manifest is missing: {manifest_path}")

manifest = json.loads(manifest_path.read_text())
uuid_suffix = re.compile(
    r"^(?P<stem>.+?)_\d+_[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}(?P<extension>\.[^.]+)$"
)


def image_pixel_size(path):
    result = subprocess.run(
        ["sips", "-g", "pixelWidth", "-g", "pixelHeight", str(path)],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        return None
    width = None
    height = None
    for line in result.stdout.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[0] == "pixelWidth:":
            width = int(parts[1])
        elif len(parts) >= 2 and parts[0] == "pixelHeight:":
            height = int(parts[1])
    if width is None or height is None:
        return None
    return width, height


def normalize_landscape_orientation(path, pass_name):
    # XCUIScreen screenshots come from the simulator's portrait-native frame
    # buffer even when the interface is landscapeLeft. Rotate only the raw
    # portrait-shaped landscape captures; already-normalized files are left
    # untouched. sips positive rotation is clockwise, so 270 degrees is the
    # counterclockwise correction for landscapeLeft.
    if "landscape" not in pass_name:
        return
    size = image_pixel_size(path)
    if size is None:
        raise SystemExit(f"error: unable to inspect image dimensions: {path}")
    width, height = size
    if height > width:
        result = subprocess.run(
            ["sips", "-r", "270", str(path)],
            capture_output=True,
            text=True,
        )
        if result.returncode != 0:
            raise SystemExit(f"error: unable to rotate landscape attachment {path}: {result.stderr.strip()}")


def validate_image_orientation(path, pass_name):
    size = image_pixel_size(path)
    if size is None:
        raise SystemExit(f"error: unable to inspect normalized image dimensions: {path}")
    width, height = size
    expected_size = (2048, 1536) if "landscape" in pass_name else (1536, 2048)
    if (width, height) != expected_size:
        raise SystemExit(
            f"error: capture dimensions for {path} are {width}x{height}, expected {expected_size[0]}x{expected_size[1]}"
        )


def manifest_method(test_identifier):
    method = test_identifier.rsplit("/", 1)[-1]
    if method.endswith("()"):
        method = method[:-2]
    return method


image_attachments_by_method = {}
for test_entry in manifest:
    method = manifest_method(test_entry.get("testIdentifier", ""))
    if not method:
        continue
    for attachment in test_entry.get("attachments", []):
        # Failure diagnostics (text hierarchies, plists and screen recordings)
        # remain in the raw xcresult export. The review artifact directories
        # are reserved for the deterministic image capture matrix.
        exported_name = attachment.get("exportedFileName", "")
        suggested_name = attachment.get("suggestedHumanReadableName", "")
        suffix = Path(exported_name or suggested_name).suffix.lower()
        if suffix == ".png":
            image_attachments_by_method.setdefault(method, []).append(attachment)

expected_methods = {test_method for _, test_method, _ in specs}
unexpected_methods = sorted(set(image_attachments_by_method) - expected_methods)
if unexpected_methods:
    raise SystemExit(
        "error: exported image attachments for unexpected test method(s): " + ", ".join(unexpected_methods)
    )

total_copied = 0
for pass_name, test_method, expected_count in specs:
    attachments = image_attachments_by_method.get(test_method, [])
    output_dir = artifact_root / pass_name
    output_dir.mkdir(parents=True, exist_ok=True)
    copied_names = []
    capture_indices = []
    name_pattern = re.compile(r"^(\d{2})-" + re.escape(pass_name) + r"-.+")

    for index, attachment in enumerate(attachments, start=1):
        exported_name = attachment.get("exportedFileName", "")
        if not exported_name:
            continue
        source = export_dir / exported_name
        if not source.is_file():
            source = export_dir / os.path.basename(exported_name)
        if not source.is_file():
            raise SystemExit(f"error: exported attachment is missing: {exported_name}")

        suggested = attachment.get("suggestedHumanReadableName", "")
        clean = os.path.basename(suggested).replace("/", "-") or f"attachment-{index}.png"
        match = uuid_suffix.match(clean)
        if match:
            clean = match.group("stem") + match.group("extension")
        if not os.path.splitext(clean)[1]:
            clean += source.suffix or ".png"
        if Path(clean).suffix.lower() != ".png":
            raise SystemExit(f"error: cleaned attachment is not a PNG for {pass_name}: {clean}")
        if clean in copied_names:
            raise SystemExit(f"error: duplicate cleaned attachment name in {pass_name}: {clean}")

        stem = os.path.splitext(clean)[0]
        capture_match = name_pattern.match(stem)
        if capture_match is None:
            raise SystemExit(
                f"error: cleaned attachment name does not match the deterministic pass contract for {pass_name}: {clean}"
            )
        capture_indices.append(int(capture_match.group(1)))

        destination = output_dir / clean
        shutil.copy2(source, destination)
        normalize_landscape_orientation(destination, pass_name)
        validate_image_orientation(destination, pass_name)
        copied_names.append(clean)

    copied = len(copied_names)
    if copied == 0:
        raise SystemExit(f"error: no image attachments were exported for {pass_name}")
    if copied != expected_count:
        raise SystemExit(
            f"error: expected {expected_count} image attachment(s) for {pass_name} but exported {copied}"
        )
    if sorted(capture_indices) != list(range(1, expected_count + 1)):
        raise SystemExit(
            f"error: capture numbering for {pass_name} is {sorted(capture_indices)}, expected 1...{expected_count}"
        )
    print(f"exported {copied} image attachment(s) to {output_dir}", file=sys.stderr)
    total_copied += copied

print(
    f"exported {total_copied} image attachment(s) across {len(specs)} visual capture pass(es)",
    file=sys.stderr,
)
PY
}

run_capture_group() {
    local group_name="$1"
    local appearance="$2"
    local increase_contrast="$3"
    local reduce_transparency="$4"
    shift 4

    if [[ $# -eq 0 ]]; then
        echo "error: visual capture group has no passes: $group_name" >&2
        return 2
    fi

    local result_bundle="$RESULT_ROOT/$group_name.xcresult"
    local export_dir="$EXPORT_ROOT/$group_name"
    local log_file="$LOG_ROOT/$group_name-xcodebuild.log"
    local only_testing_args=()
    local pass_names=()
    local spec pass_name test_method expected_count

    for spec in "$@"; do
        IFS='|' read -r pass_name test_method expected_count <<< "$spec"
        if [[ -z "$pass_name" || -z "$test_method" || -z "$expected_count" ]]; then
            echo "error: malformed visual capture spec: $spec" >&2
            return 2
        fi
        only_testing_args+=("-only-testing:HOMEosUITests/HOMEosVisualScreenshotTests/$test_method")
        pass_names+=("$pass_name")
    done

    echo "capturing $group_name (${pass_names[*]}) on simulator $DEVICE_UDID ($appearance, contrast $increase_contrast, reduce transparency $reduce_transparency)" >&2

    xcrun simctl ui "$DEVICE_UDID" appearance "$appearance" >/dev/null
    xcrun simctl ui "$DEVICE_UDID" increase_contrast "$increase_contrast" >/dev/null
    if [[ "$reduce_transparency" == "YES" ]]; then
        set_reduce_transparency YES
    else
        set_reduce_transparency NO
    fi
    mkdir -p "$export_dir"

    local test_status=0
    set +e
    run_xcodebuild \
        test-without-building \
        -xctestrun "$XCTESTRUN_FILE" \
        -destination "platform=iOS Simulator,id=$DEVICE_UDID" \
        -resultBundlePath "$result_bundle" \
        "${only_testing_args[@]}" \
        -parallel-testing-enabled NO \
        -test-timeouts-enabled YES \
        -default-test-execution-time-allowance 180 \
        -maximum-test-execution-time-allowance 240 \
        -testLanguage en \
        -testRegion US \
        >"$log_file" 2>&1
    test_status=$?
    set -e

    # xcodebuild can report success for a typo in -only-testing while running
    # zero tests. Require every exact method result before accepting the group.
    local missing_pass=0
    for spec in "$@"; do
        IFS='|' read -r pass_name test_method expected_count <<< "$spec"
        if ! grep -F "HOMEosVisualScreenshotTests $test_method]' passed" "$log_file" >/dev/null 2>&1; then
            echo "error: $test_method did not pass for $pass_name in $group_name; see $log_file" >&2
            missing_pass=1
        fi
    done
    if [[ $missing_pass -ne 0 ]]; then
        tail -n 100 "$log_file" >&2 || true
        return 1
    fi

    if [[ ! -d "$result_bundle" ]]; then
        echo "error: xcodebuild did not create result bundle: $result_bundle" >&2
        return 1
    fi
    if ! xcrun xcresulttool export attachments \
        --path "$result_bundle" \
        --output-path "$export_dir" >&2; then
        echo "error: xcresulttool attachment export failed for $result_bundle" >&2
        return 1
    fi
    if ! organize_group_attachments "$export_dir" "$@"; then
        return 1
    fi

    if [[ $test_status -ne 0 ]]; then
        echo "error: visual capture group failed: $group_name" >&2
        tail -n 100 "$log_file" >&2 || true
        return "$test_status"
    fi
}

append_pass_spec() {
    local pass_name="$1"
    local group_kind=""
    local spec=""

    case "$pass_name" in
        landscape-light)
            group_kind=standard-light
            spec="$pass_name|testCaptureLandscapeLightPass|12"
            ;;
        landscape-dark)
            group_kind=standard-dark
            spec="$pass_name|testCaptureLandscapeDarkPass|5"
            ;;
        portrait-light)
            group_kind=standard-light
            spec="$pass_name|testCapturePortraitLightPass|6"
            ;;
        portrait-dark)
            group_kind=standard-dark
            spec="$pass_name|testCapturePortraitDarkPass|5"
            ;;
        landscape-accessibility-ax1)
            group_kind=standard-light
            spec="$pass_name|testCaptureLandscapeAccessibilityAX1Pass|2"
            ;;
        landscape-accessibility-ax3)
            group_kind=standard-light
            spec="$pass_name|testCaptureLandscapeAccessibilityAX3Pass|3"
            ;;
        landscape-accessibility-ax5)
            group_kind=standard-light
            spec="$pass_name|testCaptureLandscapeAccessibilityAX5Pass|2"
            ;;
        portrait-accessibility-ax5)
            group_kind=standard-light
            spec="$pass_name|testCapturePortraitAccessibilityAX5Pass|2"
            ;;
        landscape-contrast-light)
            group_kind=contrast-light
            spec="$pass_name|testCaptureLandscapeContrastLightPass|2"
            ;;
        landscape-contrast-dark)
            group_kind=contrast-dark
            spec="$pass_name|testCaptureLandscapeContrastDarkPass|2"
            ;;
        landscape-transparency-light)
            group_kind=transparency-light
            spec="$pass_name|testCaptureLandscapeTransparencyLightPass|2"
            ;;
        landscape-transparency-dark)
            group_kind=transparency-dark
            spec="$pass_name|testCaptureLandscapeTransparencyDarkPass|2"
            ;;
        landscape-contrast-transparency-light)
            group_kind=combined-light
            spec="$pass_name|testCaptureLandscapeContrastTransparencyLightPass|2"
            ;;
        landscape-contrast-transparency-dark)
            group_kind=combined-dark
            spec="$pass_name|testCaptureLandscapeContrastTransparencyDarkPass|2"
            ;;
        *)
            echo "error: unknown visual capture pass: $pass_name" >&2
            return 2
            ;;
    esac

    case "$group_kind" in
        standard-light)
            standard_light_capture_specs+=("$spec")
            ;;
        standard-dark)
            standard_dark_capture_specs+=("$spec")
            ;;
        contrast-light)
            contrast_light_capture_specs+=("$spec")
            ;;
        contrast-dark)
            contrast_dark_capture_specs+=("$spec")
            ;;
        transparency-light)
            transparency_light_capture_specs+=("$spec")
            ;;
        transparency-dark)
            transparency_dark_capture_specs+=("$spec")
            ;;
        combined-light)
            combined_light_capture_specs+=("$spec")
            ;;
        combined-dark)
            combined_dark_capture_specs+=("$spec")
            ;;
        *)
            echo "error: internal visual capture grouping failure for $pass_name" >&2
            return 2
            ;;
    esac
}

standard_light_capture_specs=()
standard_dark_capture_specs=()
contrast_light_capture_specs=()
contrast_dark_capture_specs=()
transparency_light_capture_specs=()
transparency_dark_capture_specs=()
combined_light_capture_specs=()
combined_dark_capture_specs=()

if [[ $# -gt 0 ]]; then
    for requested_pass in "$@"; do
        append_pass_spec "$requested_pass"
    done
else
    append_pass_spec "landscape-light"
    append_pass_spec "landscape-dark"
    append_pass_spec "portrait-light"
    append_pass_spec "portrait-dark"
    append_pass_spec "landscape-contrast-light"
    append_pass_spec "landscape-contrast-dark"
    append_pass_spec "landscape-transparency-light"
    append_pass_spec "landscape-transparency-dark"
    append_pass_spec "landscape-contrast-transparency-light"
    append_pass_spec "landscape-contrast-transparency-dark"
    append_pass_spec "landscape-accessibility-ax1"
    append_pass_spec "landscape-accessibility-ax3"
    append_pass_spec "landscape-accessibility-ax5"
    append_pass_spec "portrait-accessibility-ax5"
fi

# Pass specs are validated above before any destructive step below: an invalid
# capture name must not wipe existing review artifacts or mutate the simulator.
# These paths are owned by this script. DerivedData is intentionally retained
# so repeated capture runs remain incremental; result bundles, raw exports,
# review artifacts and logs are regenerated deterministically on every run.
trap reset_simulator_state EXIT
rm -rf "$ARTIFACT_ROOT" "$EXPORT_ROOT" "$RESULT_ROOT" "$LOG_ROOT"
mkdir -p "$ARTIFACT_ROOT" "$EXPORT_ROOT" "$RESULT_ROOT" "$LOG_ROOT"
reset_simulator_state

build_visual_tests

# Light and dark passes run in separate groups so `simctl ui appearance`
# matches the pass. Mixing them in one light-forced batch previously exported
# light screenshots under dark filenames.
if [[ ${#standard_light_capture_specs[@]} -gt 0 ]]; then
    run_capture_group "standard-light" "light" "disabled" "NO" "${standard_light_capture_specs[@]}"
fi
if [[ ${#standard_dark_capture_specs[@]} -gt 0 ]]; then
    run_capture_group "standard-dark" "dark" "disabled" "NO" "${standard_dark_capture_specs[@]}"
fi
if [[ ${#contrast_light_capture_specs[@]} -gt 0 ]]; then
    run_capture_group "increase-contrast-light" "light" "enabled" "NO" "${contrast_light_capture_specs[@]}"
fi
if [[ ${#contrast_dark_capture_specs[@]} -gt 0 ]]; then
    run_capture_group "increase-contrast-dark" "dark" "enabled" "NO" "${contrast_dark_capture_specs[@]}"
fi
if [[ ${#transparency_light_capture_specs[@]} -gt 0 ]]; then
    run_capture_group "reduce-transparency-light" "light" "disabled" "YES" "${transparency_light_capture_specs[@]}"
fi
if [[ ${#transparency_dark_capture_specs[@]} -gt 0 ]]; then
    run_capture_group "reduce-transparency-dark" "dark" "disabled" "YES" "${transparency_dark_capture_specs[@]}"
fi
if [[ ${#combined_light_capture_specs[@]} -gt 0 ]]; then
    run_capture_group "increase-contrast-reduce-transparency-light" "light" "enabled" "YES" "${combined_light_capture_specs[@]}"
fi
if [[ ${#combined_dark_capture_specs[@]} -gt 0 ]]; then
    run_capture_group "increase-contrast-reduce-transparency-dark" "dark" "enabled" "YES" "${combined_dark_capture_specs[@]}"
fi

printf '%s\n' "$ARTIFACT_ROOT"
