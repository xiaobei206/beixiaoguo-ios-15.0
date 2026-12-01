#!/usr/bin/env python3
import json
import sys

settings = json.load(sys.stdin)
if not settings:
    raise SystemExit("xcodebuild returned no build settings")
failures = []
for target in settings:
    name = target.get("target", "<unknown>")
    values = target.get("buildSettings", {})
    deployment = values.get("IPHONEOS_DEPLOYMENT_TARGET")
    if deployment is not None and deployment != "15.0":
        failures.append(f"{name}: IPHONEOS_DEPLOYMENT_TARGET={deployment}")
    if values.get("PRODUCT_BUNDLE_IDENTIFIER") == "com.xiaobei206.beixiaoguo":
        if deployment != "15.0":
            failures.append(f"{name}: app target is not exactly iOS 15.0")
        if values.get("INFOPLIST_KEY_CFBundleDisplayName") != "贝小果":
            failures.append(f"{name}: display name is not 贝小果")
if failures:
    print("\n".join(failures), file=sys.stderr)
    raise SystemExit(1)
print(f"Checked {len(settings)} Xcode build-setting target entries.")
