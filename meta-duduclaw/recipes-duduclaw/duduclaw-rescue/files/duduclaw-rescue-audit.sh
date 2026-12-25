#!/bin/sh
# DuDuClaw OS — Entry B boot audit marker.
#
# Run automatically by duduclaw-rescue-audit.service as root before the rescue
# shell starts. Entry B does not auto-unlock or auto-mount /data; when /data is
# not mounted, record the audit event in volatile /run/duduclaw-rescue and the
# system journal so rescue boot succeeds without exposing /data.
set -eu

PRIMARY_DIR="/data/system/audit/rescue"
VOLATILE_DIR="/run/duduclaw-rescue"
LOG_FILE="rescue-boot-audit.jsonl"

TS="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
BOOT_ID="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)"

data_mounted=0
if command -v mountpoint >/dev/null 2>&1 && mountpoint -q /data; then
	data_mounted=1
fi

LOG_DIR=""
if [ "${data_mounted}" -eq 1 ] && mkdir -p "${PRIMARY_DIR}" 2>/dev/null && chmod 0700 "${PRIMARY_DIR}" 2>/dev/null; then
	LOG_DIR="${PRIMARY_DIR}"
elif mkdir -p "${VOLATILE_DIR}" 2>/dev/null && chmod 0700 "${VOLATILE_DIR}" 2>/dev/null; then
	LOG_DIR="${VOLATILE_DIR}"
	logger -t duduclaw-rescue "INFO: /data not mounted in rescue mode; recording volatile audit marker in ${VOLATILE_DIR}" 2>/dev/null || true
else
	logger -t duduclaw-rescue "WARNING: neither /data nor ${VOLATILE_DIR} is writable; audit marker recorded to journal only" 2>/dev/null || true
fi

if [ -n "${LOG_DIR}" ]; then
	LOG_PATH="${LOG_DIR}/${LOG_FILE}"
	touch "${LOG_PATH}"
	chmod 0600 "${LOG_PATH}"
	printf '{"event":"entry_b_rescue_boot","booted_at":"%s","boot_id":"%s","audit_dir":"%s","data_mounted":%s}\n' \
		"${TS}" "${BOOT_ID}" "${LOG_DIR}" "${data_mounted}" >>"${LOG_PATH}"
	chattr +a "${LOG_PATH}" 2>/dev/null || true
fi

logger -t duduclaw-rescue "Entry B rescue mode booted at ${TS} (boot_id=${BOOT_ID}, audit_dir=${LOG_DIR:-journal-only}, data_mounted=${data_mounted})" 2>/dev/null || true
