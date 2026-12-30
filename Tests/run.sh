#!/bin/bash
# Tests of the parts that need no viewer. On Linux: apt install libgnustep-base-dev libopenblas-dev clang.
set -e
cd "$(dirname "$0")/.."
mkdir -p build-tests
if [ "$(uname)" = Darwin ]; then BLAS="-framework Accelerate"; OBJC="-framework Foundation -fno-objc-arc"; else BLAS="-lopenblas"; OBJC="$(gnustep-config --objc-flags | sed 's/-MMD -MP//') -fobjc-runtime=gcc $(gnustep-config --base-libs) -Wno-everything -I$(dirname "$(find /usr/lib/gcc -path '*objc/objc.h' | head -1)")/.."; fi
cc -O2 -Wall -Wextra -I Sources Tests/test_core.c Sources/HTCore.c Sources/HTNet.c Sources/HTRef.c -o build-tests/core $BLAS -lm
build-tests/core Sources/Model/ventricles.htnet
clang -I Sources Tests/test_report.m Sources/HTReport.m Sources/HTRef.c -x none $OBJC -lm -o build-tests/report 2>&1 | grep -E "error" || true
build-tests/report
