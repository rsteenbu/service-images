#!/bin/sh
# Render mktxp.conf from the template with the password from a docker-compose
# file-based secret, then hand off to the image's default CMD (mktxp export).
set -eu

: "${MKTXP_PASSWORD_FILE:=/run/secrets/mktxp_password}"
: "${MKTXP_TEMPLATE:=/mktxp.conf.template}"
: "${MKTXP_CFG_DIR:=/etc/mktxp}"

if [ ! -r "$MKTXP_PASSWORD_FILE" ]; then
  echo "entrypoint: MKTXP_PASSWORD_FILE ($MKTXP_PASSWORD_FILE) not readable" >&2
  exit 1
fi
if [ ! -r "$MKTXP_TEMPLATE" ]; then
  echo "entrypoint: MKTXP_TEMPLATE ($MKTXP_TEMPLATE) not readable" >&2
  exit 1
fi

python3 - <<'PY'
import os
pw_path = os.environ['MKTXP_PASSWORD_FILE']
tmpl_path = os.environ['MKTXP_TEMPLATE']
out_path = os.path.join(os.environ['MKTXP_CFG_DIR'], 'mktxp.conf')

with open(pw_path, 'r') as f:
    pw = f.read().strip()
with open(tmpl_path, 'r') as f:
    tmpl = f.read()

rendered = tmpl.replace('__MKTXP_PASSWORD__', pw)
with open(out_path, 'w') as f:
    f.write(rendered)
os.chmod(out_path, 0o600)
PY

exec "$@"
