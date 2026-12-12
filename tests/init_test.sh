#!/bin/sh
# Init script: syntax and the crontab block (idempotent, keeps other lines, removed when disabled).
set -e
sh -n root/etc/init.d/xcore-panel
. /lib/functions.sh
. root/etc/init.d/xcore-panel
export XCORE_PANEL_CRONTAB=/tmp/xcore-panel-test-cron
fail() { echo "FAIL: $*"; exit 1; }
printf '* * * * * keep-me\n0 1 * * * old # xcore-panel\n# xcore-panel begin\n* * * * * keep-two\n' > $XCORE_PANEL_CRONTAB

# the shipped default is off
uci set xcore-panel.main.enabled=1
xcore_panel_cron
grep -q '^0 3 \* \* 2 .*update.uc geo # xcore-panel$' $XCORE_PANEL_CRONTAB || fail "geo line"
grep -q '^0 7 \* \* \* .*update.uc sub # xcore-panel$' $XCORE_PANEL_CRONTAB || fail "sub line"
grep -q keep-me $XCORE_PANEL_CRONTAB || fail "other line lost"
grep -q "old #" $XCORE_PANEL_CRONTAB && fail "stale tagged line kept"
grep -q keep-two $XCORE_PANEL_CRONTAB || fail "line after a begin marker without end lost"
cp $XCORE_PANEL_CRONTAB /tmp/xcore-panel-test-cron.1
xcore_panel_cron
cmp -s $XCORE_PANEL_CRONTAB /tmp/xcore-panel-test-cron.1 || fail "not idempotent"
[ "$(grep -c 'update.uc geo' $XCORE_PANEL_CRONTAB)" = 1 ] || fail "line repeated"

uci set xcore-panel.main.xray_cron='0 4 * * *'
xcore_panel_cron
grep -q 'xray auto' $XCORE_PANEL_CRONTAB && fail "xray line with auto-update off"
uci set xcore-panel.main.xray_auto=1
uci set xcore-panel.main.restart_auto=1
uci set xcore-panel.main.restart_cron='0 5 * * *'
xcore_panel_cron
grep -q '^0 4 \* \* \* .*update.uc xray auto # xcore-panel$' $XCORE_PANEL_CRONTAB || fail "xray auto line"
grep -q '^0 5 \* \* \* /etc/init.d/xcore-panel restart # xcore-panel$' $XCORE_PANEL_CRONTAB || fail "restart line"

uci set xcore-panel.main.geo_auto=0
xcore_panel_cron
grep -q 'update.uc geo' $XCORE_PANEL_CRONTAB && fail "geo line with geo_auto 0"
uci set xcore-panel.main.geo_auto=1
xcore_panel_cron
grep -q 'update.uc geo' $XCORE_PANEL_CRONTAB || fail "geo line with geo_auto 1"

uci set xcore-panel.main.mem_guard=0
xcore_panel_cron
grep -q memcheck $XCORE_PANEL_CRONTAB && fail "memcheck line with guard off"
uci set xcore-panel.main.mem_guard=1
xcore_panel_cron
grep -q memcheck $XCORE_PANEL_CRONTAB || fail "memcheck line missing"
uci set xcore-panel.main.enabled=0
xcore_panel_cron
grep -q "# xcore-panel\$" $XCORE_PANEL_CRONTAB && fail "lines kept when disabled"
grep -q keep-me $XCORE_PANEL_CRONTAB || fail "other line lost on disable"
# killswitch: table text for the LAN interface; the early init has valid syntax
sh -n root/etc/init.d/xcore-panel-killswitch
sed 's/@LAN@/br-x/g' root/usr/share/xcore-panel/killswitch.nft | grep -q 'iifname "br-x" oifname != "br-x" drop' || fail "killswitch rule"
nft() { echo "$*" >> /tmp/xcore-panel-test-nft; cat > /dev/null; }
rm -f /tmp/xcore-panel-test-nft
uci set xcore-panel.main.enabled=1; uci set xcore-panel.main.killswitch=0
ks_on; [ -f /tmp/xcore-panel-test-nft ] && fail "killswitch loaded while off"
uci set xcore-panel.main.killswitch=1
ks_on; grep -q -- '-f -' /tmp/xcore-panel-test-nft || fail "killswitch not loaded"
ks_off; grep -q 'delete table inet xcore_panel_ks' /tmp/xcore-panel-test-nft || fail "killswitch not removed"
# reload skips the restart only while the built config and the routing/memory settings match
DIR=/tmp/xcore-panel-test-run; rm -rf $DIR; mkdir -p $DIR
unchanged && fail "unchanged without a running config"
cp $DIR/next/config.json $DIR/next/xcore-panel.nft $DIR/next/killswitch.nft $DIR/
config_load xcore-panel
echo "0x00000100 100 GOMEMLIMIT=$(( $(mem_limit) * 3 / 4 ))MiB" > $DIR/stamp
unchanged || fail "same config seen as changed"
uci set xcore-panel.main.conn_idle=200
unchanged && fail "policy change not seen"
uci set xcore-panel.main.conn_idle=120
uci set xcore-panel.main.mem_limit=400
unchanged && fail "memory limit change not seen"
# a rejected new config keeps the running core; memcheck restarts at most every 10 minutes
xray_pid() { echo 1; }; restart() { echo restarted >> $DIR/restarts; }
uci set xcore-panel.main.conn_idle=120
UC=false; reload_service && fail "reload accepted a bad build"
[ -e $DIR/restarts ] && fail "bad build restarted the core"
grep -q '"level":"error"' $DIR/problems.json || fail "bad build not in problems.json"
UC="ucode -L root/usr/share/xcore-panel/lib"
sed() { echo 999999; }
rm -f /var/run/xcore-panel.memcheck; memcheck; [ -e $DIR/restarts ] || fail "memcheck did not restart"
rm -f $DIR/restarts; memcheck; [ -e $DIR/restarts ] && fail "memcheck cooldown"
unset -f sed
# the generated killswitch file wins over the shipped one
nft() { cat > /tmp/xcore-panel-test-ks; }
echo 'generated-ks' > $DIR/killswitch.nft; ks_on; grep -q generated-ks /tmp/xcore-panel-test-ks || fail "generated killswitch file not used"
echo "init_test ok"
