"""Mikrotik backup freshness Prometheus exporter.

Scans a directory of backups (filename pattern: <device>-<YYYYMMDD>.<ext>)
and for each device+format reports:

- mikrotik_backup_age_seconds{device, format}  — age of newest file
- mikrotik_backup_count{device, format}        — retained file count

Fresh scan happens on every /metrics scrape, so there is no polling
timer to tune.
"""
import os
import re
import time
from prometheus_client import start_http_server, REGISTRY
from prometheus_client.core import GaugeMetricFamily

BACKUP_DIR = os.environ.get('BACKUP_DIR', '/data')
PORT = int(os.environ.get('PORT', '9177'))
# device name = everything before the final "-YYYYMMDD" segment; format is 'rsc' or 'backup'.
FILE_RE = re.compile(r'^(mikro-[a-z0-9-]+?)-(\d{8})\.(rsc|backup)$')


class BackupCollector:
    def collect(self):
        newest = {}
        counts = {}
        try:
            entries = os.listdir(BACKUP_DIR)
        except OSError as exc:
            print(f'cannot list {BACKUP_DIR}: {exc}', flush=True)
            entries = []
        for name in entries:
            m = FILE_RE.match(name)
            if not m:
                continue
            device, _date, fmt = m.groups()
            try:
                mtime = os.stat(os.path.join(BACKUP_DIR, name)).st_mtime
            except OSError:
                continue
            key = (device, fmt)
            if key not in newest or mtime > newest[key]:
                newest[key] = mtime
            counts[key] = counts.get(key, 0) + 1

        now = time.time()
        age_g = GaugeMetricFamily(
            'mikrotik_backup_age_seconds',
            'Age in seconds of the newest Mikrotik backup file for this device/format',
            labels=['device', 'format'],
        )
        count_g = GaugeMetricFamily(
            'mikrotik_backup_count',
            'Number of retained Mikrotik backup files for this device/format',
            labels=['device', 'format'],
        )
        for (device, fmt), mtime in newest.items():
            age_g.add_metric([device, fmt], max(0.0, now - mtime))
        for (device, fmt), c in counts.items():
            count_g.add_metric([device, fmt], c)
        yield age_g
        yield count_g


def main():
    REGISTRY.register(BackupCollector())
    start_http_server(PORT)
    print(f'serving on :{PORT}, scanning {BACKUP_DIR}', flush=True)
    while True:
        time.sleep(3600)


if __name__ == '__main__':
    main()
