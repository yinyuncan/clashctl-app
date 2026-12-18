#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swiftc -O pacd.swift -o pacd
echo "Built $(pwd)/pacd"
