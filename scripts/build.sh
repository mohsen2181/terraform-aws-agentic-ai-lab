#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
rm -rf build/stage
mkdir -p build/stage/{direct,agent}
cp src/direct/*.py build/stage/direct/
cp src/agent/*.py build/stage/agent/
python3 -m pip install --platform manylinux2014_aarch64 --implementation cp --python-version 3.12 --only-binary=:all: --target build/stage/agent -r src/agent/requirements.txt
python3 - <<'EOF'
import shutil
for name in ('direct','agent'):
    shutil.make_archive('build/'+name,'zip','build/stage/'+name)
EOF
