#!/bin/bash
# Compila o AcerTurbo.kext. Precisa do Xcode (ou das Command Line Tools: xcode-select --install).
set -e
cd "$(dirname "$0")"
SDK=$(xcrun --sdk macosx --show-sdk-path)
KH="$SDK/System/Library/Frameworks/Kernel.framework/Headers"
OUT=build/AcerTurbo.kext
rm -rf build && mkdir -p "$OUT/Contents/MacOS"
cp Info.plist "$OUT/Contents/Info.plist"

COMMON="-arch x86_64 -mmacosx-version-min=10.15 -isysroot $SDK -I$KH -mkernel -fno-builtin -fno-common -fno-stack-protector -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT -O2 -Wall"

xcrun clang   $COMMON -x c -c kmod_info.c -o build/kmod_info.o
xcrun clang++ $COMMON -x c++ -std=c++17 -fapple-kext -fno-rtti -fno-exceptions -c AcerTurbo.cpp -o build/AcerTurbo.o
xcrun clang++ -arch x86_64 -mmacosx-version-min=10.15 -isysroot $SDK -nostdlib \
  -Xlinker -kext -Xlinker -export_dynamic \
  build/kmod_info.o build/AcerTurbo.o -lkmod -lkmodc++ -lcc_kext \
  -o "$OUT/Contents/MacOS/AcerTurbo"

xcrun swiftc -O tools/cpudiag.swift -o build/cpudiag
xcrun swiftc -O tools/power.swift -o build/power
xcrun swiftc -O tools/battery.swift -o build/battery
xcrun swiftc -O tools/gpuprobe.swift -o build/gpuprobe
xcrun swiftc -O tools/backlight.swift -o build/backlight

echo ""
echo "Pronto: $(pwd)/$OUT"
echo "Diagnostico: $(pwd)/build/cpudiag"
