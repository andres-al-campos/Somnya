#!/bin/bash
# Test: free fall then an impact is a fall off the bed; a pickup or a roll-over is not.
#
# The envelopes are excerpts of real windows (gravity-removed accel magnitude, 32 Hz): the two
# recorded falls (5 Dec 2026, and one staged on 8 Dec) and the two hardest pickups of early Dec.

cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/main.swift" <<'SWIFT'
import Foundation
let cases: [(String, [Double], Bool)] = [
    ("fall, 5 Dec", [0.08, 0.1, 0.18, 0.31, 0.5, 0.67, 0.79, 0.87, 0.74, 0.56, 1.19, 0.38, 1.07, 1.08, 0.98, 1.26, 1.21, 1.01, 0.94, 0.92, 1.2, 1.01, 0.97, 0.94, 6.42, 1.0, 1.2, 1.25, 1.73], true),
    ("fall staged off the bed", [0.01, 0.01, 0.02, 0.03, 0.04, 0.08, 0.19, 0.23, 0.36, 0.61, 0.66, 0.87, 0.86, 0.86, 0.92, 0.95, 0.95, 0.98, 1.0, 12.85, 1.5, 1.44, 1.47, 1.37, 4.68, 1.29, 1.08], true),
    ("pickup, 2 Dec", [0.26, 0.29, 0.32, 0.37, 0.34, 0.34, 0.36, 0.32, 0.26, 0.29, 0.27, 0.22, 0.29, 0.44, 0.59, 0.53, 0.46, 0.38, 0.38, 0.39, 0.26, 0.18, 0.48, 1.29, 0.55, 0.34], false),
    ("pickup, 1 Dec", [0.4, 0.43, 0.47, 0.44, 0.35, 0.2, 0.28, 0.41, 0.46, 0.38, 0.17, 0.11, 0.16, 0.29, 0.28, 0.16, 0.27, 0.23, 0.36, 0.33, 0.2, 0.45, 0.8, 0.65, 2.06, 0.83, 0.31], false),
    ("a still night", Array(repeating: 0.01, count: 960), false),
]
var bad = 0
for (name, env, want) in cases where (FallDetector.landing(in: env, hz: 32) != nil) != want {
    print("    \(name): \(want ? "missed" : "called a fall")"); bad += 1
}
exit(bad == 0 ? 0 : 1)
SWIFT
if ! out=$(swiftc -o "$tmp/check" "$tmp/main.swift" Sources/Session/FallDetector.swift 2>&1); then
    echo "✗ fall-detector: the detector didn't compile on its own:"; echo "$out" | head -20 | sed 's/^/    /'
    echo "    Keep Sources/Session/FallDetector.swift to Foundation, so this check runs without a simulator."
    exit 1
fi
if ! out=$("$tmp/check"); then
    echo "✗ fall-detector: a window was judged wrong:"; echo "$out"
    echo "    Tune the thresholds in FallDetector, and fall_landing in analysis/somnya_analyze/autostop.py with them."
    exit 1
fi
echo "✓ fall-detector: both recorded falls are caught, pickups and still nights aren't"
