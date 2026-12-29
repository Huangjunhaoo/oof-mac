#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$(mktemp -d "${TMPDIR:-/tmp}/SproutStress.XXXXXXXX")"
trap 'rm -rf -- "$out"' EXIT
flags=(-g -O2 -Wall -arch arm64 -mmacosx-version-min=15.0 -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=all)
for f in Room Sprout; do
  clang -std=c11 "${flags[@]}" -c "$f.c" -o "$out/$f.o"
done
for f in Freeze Glue; do
  clang++ -std=c++20 "${flags[@]}" -DNDEBUG -ffp-contract=off -fno-fast-math -IOnward/include -c "$f.cpp" -o "$out/$f.o"
done
for f in DJFilterChecks DeBoomChecks TimbreChecks DensityChecks VariationChecks InflectionChecks JazzChecks SpiritualChecks DubSlotChecks DubArchiveChecks PhraseLoopChecks SelectedUndoChecks LongMaterialChecks SustainChecks SmartSustainChecks DenseSustainChecks SpreadChecks SpreadStackChecks CookGainChecks MaterialFXChecks AuditionChecks MaterialCharacterChecks MaterialReaderChecks MaterialPhraseChecks DialogueChecks DialogueMeterChecks MatrixChecks stress; do
  clang -std=c11 "${flags[@]}" -c "$f.c" -o "$out/$f.o"
  clang++ "${flags[@]}" "$out"/{Sprout,Room,Freeze,Glue}.o "$out/$f.o" -framework Accelerate -o "$out/$f"
  "$out/$f"
done
