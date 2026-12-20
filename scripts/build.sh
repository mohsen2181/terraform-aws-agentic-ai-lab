#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
rm -rf build/stage
mkdir -p build/stage/{direct,agent,attractions}
cp src/direct/*.py build/stage/direct/
cp src/agent/*.py build/stage/agent/
cp src/attractions/*.py build/stage/attractions/
python3 -m pip install \
  --no-compile \
  --platform manylinux2014_aarch64 \
  --implementation cp \
  --python-version 3.12 \
  --only-binary=:all: \
  --target build/stage/agent \
  -r src/agent/requirements.txt
find build/stage -type d -name "__pycache__" -exec rm -rf {} +
find build/stage -type f -name "*.pyc" -delete
python3 - <<'PY'
import shutil
for name in ('direct', 'agent', 'attractions'):
    shutil.make_archive('build/' + name, 'zip', 'build/stage/' + name)
PY
