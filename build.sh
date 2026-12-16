#!/usr/bin/env sh
set -eu

VERSION="$(awk -F= '/^version=/{print $2}' module.prop)"
OUT="android-quasi-bypass-charge-${VERSION}.zip"

rm -f "$OUT"
zip -r9 "$OUT" \
    META-INF \
    module.prop \
    customize.sh \
    service.sh \
    uninstall.sh \
    charge_limit.conf.example

echo "Built $OUT"
