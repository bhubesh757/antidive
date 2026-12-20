#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
export PYTHONPATH=brain

echo "==> 1/5 Doctor"
python3 -m antidive_brain.doctor

echo "==> 2/5 Bytecode compile check"
python3 -m compileall -q brain/antidive_brain brain/tests

echo "==> 3/5 Unit & integration tests"
python3 -m unittest discover -s brain/tests -v

echo "==> 4/5 GUI + safety/injection eval gate"
python3 -m antidive_brain.eval_runner

echo "==> 5/5 Offline dry-run demo"
python3 -m antidive_brain.demo
