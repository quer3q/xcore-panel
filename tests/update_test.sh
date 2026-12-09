#!/bin/sh
# `update.uc xray auto` must not download when the latest tag is installed.
cur=$(xray version | sed -n 's/^Xray \([^ ]*\).*/\1/p')
d=/tmp/xcore-panel-fetch; rm -rf $d; mkdir -p $d
printf '[{"tag_name":"v%s","draft":false,"prerelease":false}]' "$cur" > $d/releases
XCORE_PANEL_FETCH_DIR=$d ucode -L /w/root/usr/share/xcore-panel/lib /w/root/usr/share/xcore-panel/update.uc xray auto || { echo "FAIL update xray auto"; exit 1; }
grep -q 'xray is current' /var/run/xcore-panel/job.json || { echo "FAIL: not current"; exit 1; }
echo "update_test ok"
