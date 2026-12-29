#!/bin/bash
# OOF! 0.5.36 (145), macOS arm64. Build the public edition from source.
set -euo pipefail
cd "$(dirname "$0")"
archive="${1:-../OOF-0.5.36.zip}"
if [[ ! -f "$archive" ]]; then
    echo "Usage: bash Source/build.sh /path/to/OOF-0.5.36.zip" >&2
    echo "Download OOF-0.5.36.zip from https://github.com/Huangjunhaoo/oof-mac/releases/tag/v0.5.36" >&2
    exit 2
fi
out="$(mktemp -d "${TMPDIR:-/tmp}/OOFBuild.XXXXXXXX")"
trap 'rm -rf -- "$out"' EXIT
app="$out/OOF!.app"
assets="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$assets"
python3 resources.py "$archive" "$assets"
python3 MakeRoom.py "$assets"
opts=(-O3 -Wall -arch arm64 -mmacosx-version-min=15.0)
for f in Sprout Output Room; do
  clang -std=c11 "${opts[@]}" -c "$f.c" -o "$out/$f.o"
done
clang++ -std=c++20 -DNDEBUG "${opts[@]}" -ffp-contract=off -fno-fast-math -IOnward/include -c Freeze.cpp -o "$out/Freeze.o"
clang++ -std=c++20 -DNDEBUG "${opts[@]}" -ffp-contract=off -fno-fast-math -c Glue.cpp -o "$out/Glue.o"
swiftflags=(-framework AudioToolbox -target arm64-apple-macosx15.0 -O -module-name OOFSampler -module-cache-path "$out/cache" -import-objc-header Sprout.h Projects.swift ProjectAudio.swift FXBank.swift Audio.swift Convergence.swift Tracks.swift Factory.swift Style.swift ClassicTouch.swift GrooveTouch.swift World.swift SignatureDrums.swift GrooveNames.swift GrooveRegions.swift LibraryIndex.swift UserGrooves.swift GrooveTags.swift GrooveTempo.swift Rhythm.swift InputStamp.swift InputTiming.swift Recording.swift PhraseTiming.swift PhraseLoop.swift QuickCook.swift UnisonGrid.swift Unison.swift VoiceFollow.swift FollowInput.swift Audition.swift Native.swift FieldBank.swift Booth.swift Lion.swift)
objects=("$out"/{Sprout,Output,Room,Freeze,Glue}.o -lc++ -framework Accelerate)

if [[ "${2:-}" == --test ]]; then
  clang -std=c11 "${opts[@]}" -framework AudioToolbox QueueChecks.c -o "$out/queue-check"
  "$out/queue-check"
  clang -std=c11 "${opts[@]}" PhaseChecks.c -o "$out/phase-check"
  "$out/phase-check"
  for check in ResonateChecks MatrixChecks DeckSpeedChecks StretchChecks ThemeChecks EchoChecks SpaceChecks FillChecks ScratchChecks MorphPerformanceChecks DrumTailChecks MaterialTailChecks UnisonLaunchChecks UnisonAnswerChecks DJFilterChecks DeBoomChecks TimbreChecks DensityChecks VariationChecks InflectionChecks JazzChecks SpiritualChecks DubSlotChecks DubArchiveChecks PhraseLoopChecks PhraseCosmosChecks SelectedUndoChecks LongMaterialChecks SustainChecks SmartSustainChecks DenseSustainChecks SpreadChecks SpreadStackChecks CookGainChecks MaterialFXChecks AuditionChecks MaterialCharacterChecks MaterialReaderChecks MaterialPhraseChecks DialogueChecks DialogueMeterChecks; do
    clang -std=c11 "${opts[@]}" -c "$check.c" -o "$out/$check.o"
    clang++ "${opts[@]}" "$out/$check.o" "$out"/{Sprout,Room,Freeze,Glue}.o -framework Accelerate -o "$out/$check"
    "$out/$check"
  done
  swiftc -j 4 "${swiftflags[@]}" -Onone -D CHECK ReceiveChecks.swift "${objects[@]}" -o "$out/check"
  (cd "$assets" && OOF_PORTABLE_TEST=1 "$out/check")
  exit 0
fi
swiftc -j 4 "${swiftflags[@]}" Tempo.swift ProjectButton.swift FXPanel.swift MusicControls.swift TrackLibrary.swift ImportView.swift TrackStrip.swift OOFMark.swift Guide.swift Face.swift RhythmScore.swift CookPanel.swift main.swift "${objects[@]}" -o "$app/Contents/MacOS/OOF"
cp -X Info.plist "$app/Contents/"
swiftc -module-cache-path "$out/cache" OOFMark.swift Icon.swift -o "$out/make-icon"
"$out/make-icon" "$assets/OOF.icns"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/OOF" --verify-package
python3 verify_assets.py "$app"
mkdir -p ../build
dest="../build/OOF!.app"
if [[ -e "$dest" ]]; then
    echo "Move the existing $dest out of the way before rebuilding." >&2
    exit 1
fi
ditto --norsrc --noextattr --noacl "$app" "$dest"
codesign --verify --deep --strict "$dest"
echo "Built $dest"
