#!/usr/bin/env bash
# 离线模拟更新故障，不接触系统服务、真实 Xray 或网络。
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
trap 'rm -rf "$WORK"' EXIT
XRAY_DIR=$WORK
make_lib "$REPO/install.sh" "$WORK/lib.sh"
# shellcheck disable=SC1091
REALITY_LIB=1 source "$WORK/lib.sh"
trap - ERR
[[ $XRAY_BIN == "$WORK/xray" && $CMD_PATH == "$WORK/reality" && $DATA_DIR == "$WORK/etc/reality" ]] || exit 1

group '内核更新'
detect_os() { :; }
sleep() { :; }
systemctl() {
  case $1 in
    is-active) [[ ! -e $WORK/stopped ]] ;;
    restart) echo restart >>"$WORK/events"; rm -f "$WORK/stopped" ;;
    *) return 1 ;;
  esac
}
write_core() { printf '#!/bin/bash\necho Xray %s\n' "$1" >"$XRAY_BIN"; chmod +x "$XRAY_BIN"; }
install_xray_core() {
  echo install >>"$WORK/events"
  case $mode in
    download) die '下载失败' ;;
    stopped) touch "$WORK/stopped"; die '停服后失败' ;;
    replaced) write_core 2; die '覆盖后失败' ;;
    broken) echo '#!/bin/false' >"$XRAY_BIN" ;;
    same) : ;;
    *) write_core 2 ;;
  esac
}
apply_config() { echo apply >>"$WORK/events"; [[ $mode != config ]]; }
printf '%s\n' 'PORT=443 SNI=test PRIVATE_KEY=key PUBLIC_KEY=key' >"$META_FILE"
write_core 1
for mode in download stopped replaced broken config; do
  : >"$WORK/events"
  no_ "$mode 返回失败" 'cmd_update'
  eq_ "$mode 保留原内核" "$(xray_version)" 1
  expected=1
  if [[ $mode == download ]]; then expected=0; fi
  eq_ "$mode 重启次数" "$(grep -c restart "$WORK/events" || true)" "$expected"
done
mode=same
: >"$WORK/events"
yes_ '同版本成功退出' 'cmd_update'
eq_ '同版本不重载配置或重启' "$(cat "$WORK/events")" install
mode=success
: >"$WORK/events"
no_ '备份失败中止更新' '(cp() { return 1; }; cmd_update)'
no_ '锁被占用时拒绝并发更新' '(exec 8>"$DATA_DIR/update.lock"; flock -n 8; cmd_update)'
yes_ '中止时未运行安装器' '[[ ! -s $WORK/events ]]'
yes_ '正常更新' 'cmd_update'
eq_ '新内核生效' "$(xray_version)" 2
eq_ '保留旧内核备份' "$("$DATA_DIR/xray.prev" version)" 'Xray 1'
eq_ '更新后重新应用配置' "$(tail -1 "$WORK/events")" apply

group '管理命令更新'
curl() {
  while [[ $# -gt 0 && $1 != -o ]]; do shift; done
  cp "$WORK/download" "$2"
}
echo old >"$CMD_PATH"
sed '$d' "$REPO/install.sh" >"$WORK/download"
no_ '拒绝语法正确但缺少入口的脚本' 'cmd_selfupdate'
eq_ '未覆盖原命令' "$(cat "$CMD_PATH")" old
cp "$REPO/install.sh" "$WORK/download"
no_ '替换失败不报成功' '(mv() { return 1; }; cmd_selfupdate)'
eq_ '替换失败仍保留原命令' "$(cat "$CMD_PATH")" old
yes_ '完整脚本可更新' 'cmd_selfupdate'
yes_ '命令可执行且与下载内容一致' '[[ -x $CMD_PATH ]] && cmp -s "$CMD_PATH" "$WORK/download"'
yes_ '相同内容跳过替换' '(mv() { return 1; }; cmd_selfupdate)'
no_ '无暂存文件残留' 'compgen -G "$CMD_PATH.??????"'
summary
