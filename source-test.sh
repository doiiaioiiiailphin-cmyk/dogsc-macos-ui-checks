#!/bin/bash
set -euo pipefail
test -n "$RUNNER_TEMP"
out="$RUNNER_TEMP/evidence"
src="$RUNNER_TEMP/source"
printf '%s\n' /Applications/Xcode*.app
for xcode in /Applications/Xcode_27*.app; do
  if [[ -d "$xcode/Contents/Developer" ]]; then
    export DEVELOPER_DIR="$xcode/Contents/Developer"
    break
  fi
done
xcodebuild -version
xcrun swift --version
case "$CASE" in
  UpdateViews|RecorderViews|ButtonViews)
    pkg="$RUNNER_TEMP/package"
    mkdir -p "$pkg"
    git -C "$src" archive HEAD | tar -xf - -C "$pkg"
    mkdir -p "$pkg/Tests/DogSCAppTests"
    cp tests/LayoutProbe.swift "$pkg/Tests/DogSCAppTests/"
    export DOGSC_TEST_APPEARANCE="$THEME"
    xcrun swiftc -swift-version 5 capture/Display.swift -o "$RUNNER_TEMP/size"
    "$RUNNER_TEMP/size" --hold 1650 > "$out/display.json" &
    display_pid=$!
    trap 'kill "$display_pid" 2>/dev/null || true' EXIT
    case "$CASE" in
      RecorderViews) suites="RecorderViews RecorderPickers RecorderCardViews" ;;
      ButtonViews) suites="ButtonViews ControlViews GroupViews SingleViews LibraryViews StatusViews" ;;
      *) suites="UpdateViews AssistantViews AssistantHistoryViews AssistantMeterViews AgentTimelineViews" ;;
    esac
    for CASE in $suites; do
      export CASE
      export DOGSC_UI_OUT="$out/$CASE"
      mkdir -p "$DOGSC_UI_OUT"
      cp "tests/$CASE.swift" "$pkg/Tests/DogSCAppTests/Scenario.swift"
      if xcrun swift build --package-path "$pkg" --build-tests --disable-automatic-resolution --jobs 3 -Xswiftc -gnone && bash ui-bundle.sh; then
        echo "$CASE ok" >> "$out/suites.txt"
      else
        echo "$CASE failed" >> "$out/suites.txt"
      fi
    done
    diff -qr "$src/Sources" "$pkg/Sources"
    diff -qr "$src/Resources" "$pkg/Resources"
    cmp "$src/Package.swift" "$pkg/Package.swift"
    cat "$out/suites.txt"
    ! grep -q failed "$out/suites.txt" || exit 1
    ;;
  widgets)
    bash capture/attribute-checkbox.sh "$src" "$out/checkbox"
    bash capture/small-button.sh "$src" "$out/small"
    ;;
  sampling)
    mkdir "$out/sampling"
    xcrun swiftc -swift-version 5 capture/Sampling.swift -o "$RUNNER_TEMP/sampling"
    "$RUNNER_TEMP/sampling" "$out/sampling"
    test -s "$out/sampling/reference.json"
    ;;
  review)
    xcrun swiftc -swift-version 5 capture/ReviewTiming.swift -o "$RUNNER_TEMP/review-timing"
    "$RUNNER_TEMP/review-timing" "$out/review.json"
    test -s "$out/review.json"
    ;;
  corners)
    grep -Fq 'RoundedRectangle(cornerRadius: 8, style: .continuous)' "$src/Sources/DogSCApp/Editor/Inspector/EditorLensTexturePicker.swift"
    xcrun swiftc -swift-version 5 capture/Corners.swift -o "$RUNNER_TEMP/corners"
    "$RUNNER_TEMP/corners" "$out/corners.json"
    test -s "$out/corners.json"
    ;;
  scene|optics)
    obj="$RUNNER_TEMP/calibration"
    mkdir "$obj" "$out/$CASE"
    target="$(uname -m)-apple-macosx14.0"
    xcrun swiftc -target "$target" -swift-version 6 -package-name DogSC -parse-as-library \
      -module-name RecorderCore -emit-library -static -emit-module \
      -emit-module-path "$obj/RecorderCore.swiftmodule" -o "$obj/libRecorderCore.a" \
      "$src"/Sources/RecorderCore/*.swift
    if [[ "$CASE" == optics ]]; then
      engine="$src/Sources/DogSCApp/MediaEngine"
      {
        echo 'import CoreImage'
        echo 'import CoreImage.CIFilterBuiltins'
        echo 'import RecorderCore'
        echo 'enum SharedFrameRenderer {'
        sed -n '603,717p;1606,1625p' "$engine/SharedFrameRenderer.swift"
        echo '}'
      } > "$obj/Optics.swift"
      xcrun swiftc -target "$target" -swift-version 5 -parse-as-library \
        -I "$obj" -L "$obj" -lRecorderCore capture/OpticsCheck.swift "$obj/Optics.swift" \
        "$engine/ScreenOpticsRenderer.swift" -o "$obj/check"
      "$obj/check" "$out/optics" "$src/Resources/AppIconMaster.png"
      test -s "$out/optics/sample-10-6.png"
    else
      xcrun swiftc -target "$target" -swift-version 5 -parse-as-library \
        -I "$obj" -L "$obj" -lRecorderCore capture/SceneChecks.swift -o "$obj/check"
      "$obj/check" "$out/scene"
      test -s "$out/scene/scene-10.json"
    fi
    ;;
  tour)
    bash motion.sh
    python3 capture/tour.py "$src" "$out/tour"
    test -s "$out/tour/ui_tour.zip"
    test -s "$out/tour/receipt.json"
    ;;
  lessons)
    bash motion.sh
    bash capture/lessons.sh "$src" "$out/lessons"
    test -s "$out/lessons/lessons.json"
    test -s "$out/lessons/ui_lessons.zip"
    ;;
  popover)
    bash motion.sh
    bash capture/popover.sh "$src" "$out/popover"
    test -s "$out/popover/popover.json"
    ;;
  layers)
    bash capture/layers.sh "$src" "$RUNNER_TEMP/layers" "$THEME"
    test -s "$RUNNER_TEMP/layers/$THEME.layers"
    mkdir "$out/layers"
    cp "$RUNNER_TEMP/layers/"{"$THEME.json","$THEME.layers"} "$out/layers/"
    ;;
  indicators)
    bash motion.sh
    bash capture/indicators.sh "$src" "$RUNNER_TEMP/indicators"
    test -s "$RUNNER_TEMP/indicators/manifest.json"
    mv "$RUNNER_TEMP/indicators" "$out/indicators"
    ;;
  film)
    bash capture/film.sh "$src" "$RUNNER_TEMP/film" "$THEME"
    test -s "$RUNNER_TEMP/film/$THEME.frames"
    mkdir "$out/film"
    cp "$RUNNER_TEMP/film/"{source.json,"$THEME.json","$THEME.frames"} "$out/film/"
    ;;
  providers)
    bash capture/providers.sh "$src" "$out/providers"
    ;;
  signature)
    bash capture/signature.sh "$src" "$out/signature"
    ;;
  take-disabled)
    bash capture/controls.sh --take-disabled "$src" "$out/take-disabled"
    test -s "$out/take-disabled/manifest.json"
    ;;
  controls)
    bash capture/controls.sh "$src" "$RUNNER_TEMP/controls"
    mv "$RUNNER_TEMP/controls" "$out/controls"
    ;;
  glyphs)
    bash capture/glyphs.sh "$src" "$RUNNER_TEMP/icon-results"
    mv "$RUNNER_TEMP/icon-results" "$out/glyphs"
    ;;
  build|RecorderViews|RecorderPickers|EditorViews|WelcomeViews|SettingsViews|TitleViews|SoundViews|CursorViews|MotionViews|AssistantViews|ControlViews|AssistantMeterViews|GroupViews|SingleViews|ButtonViews|StatusViews|ChromeViews|LibraryViews|OutputViews|CameraOutputViews|RecorderCardViews|AgentTimelineViews|AssistantHistoryViews)
    if [[ "$CASE" == MotionViews || "$CASE" == AssistantMeterViews ]]; then bash motion.sh; fi
    pkg="$RUNNER_TEMP/package"
    mkdir -p "$pkg"
    git -C "$src" archive HEAD | tar -xf - -C "$pkg"
    cmp "$src/Package.swift" "$pkg/Package.swift"
    if [[ "$CASE" == build ]]; then
      xcrun swift build --package-path "$pkg" --product DogSC -c release --disable-automatic-resolution --jobs 3
      echo "Built DogSC" > "$out/build-status.txt"
    else
      test -f "tests/$CASE.swift"
      mkdir -p "$pkg/Tests/DogSCAppTests" "$out/$CASE"
      cp "tests/$CASE.swift" "$pkg/Tests/DogSCAppTests/"
      if [[ "$CASE" == SettingsViews ]]; then
        python3 capture/appearance.py "$src" "$pkg/Tests/DogSCAppTests/SettingsViews.swift"
      fi
      if [[ "$CASE" == MotionViews ]]; then
        original="$src/Sources/DogSCApp/Capture/CaptureAreaSelectionMotion.swift"
        {
          echo 'import AppKit'
          echo '@MainActor struct AreaMotionProbe {'
          sed -n '11p' "$original"
          echo '    var seconds: Double { duration }'
          echo '    func sample(_ CACurrentMediaTime: () -> Double) -> Double {'
          echo '        let startedAt: Double = 0'
          sed -n '34,37p' "$original"
          echo '        return progress'
          echo '    }'
          echo '}'
        } > "$pkg/Tests/DogSCAppTests/AreaMotionProbe.swift"
      fi
      export DOGSC_UI_OUT="$out/$CASE"
      export DOGSC_TEST_APPEARANCE="$THEME"
      if [[ "$CASE" == ControlViews || "$CASE" == GroupViews || "$CASE" == SingleViews || "$CASE" == LibraryViews || "$CASE" == RecorderViews || "$CASE" == RecorderPickers || "$CASE" == RecorderCardViews || "$CASE" == AssistantViews || $CASE == AgentTimelineViews || $CASE == AssistantHistoryViews ]]; then
        cp tests/LayoutProbe.swift "$pkg/Tests/DogSCAppTests/"
        export CONTROL_PRINT_DIR="$RUNNER_TEMP/print-scratch"
        mkdir -p "$CONTROL_PRINT_DIR"
      fi
      xcrun swiftc -swift-version 5 capture/Display.swift -o "$RUNNER_TEMP/size"
      "$RUNNER_TEMP/size" --hold 1650 > "$out/display.json" &
      display_pid=$!
      trap 'kill "$display_pid" 2>/dev/null || true' EXIT
      xcrun swift build --package-path "$pkg" --build-tests --disable-automatic-resolution --jobs 3 -Xswiftc -gnone
      if bash ui-bundle.sh; then
        echo 'Stock zh-Hans and en bundles' > "$out/localization.txt"
      else
        echo "Fallback to Xcode runner"
        export DOGSC_UI_OUT="$out/$CASE-unbundled"
        mkdir -p "$DOGSC_UI_OUT"
        xcrun swift test --package-path "$pkg" --skip-build --disable-automatic-resolution --filter "$CASE"
        echo 'Xcode runner, no resource bundle' > "$out/localization.txt"
      fi
      test -n "$(find "$DOGSC_UI_OUT" -name '*.png' -print | head -n1)"
      if [[ -n "${CONTROL_PRINT_DIR:-}" ]] && compgen -G "$CONTROL_PRINT_DIR/*.pdf" >/dev/null; then
        python3 -m venv "$RUNNER_TEMP/qa-metrics"
        py="$RUNNER_TEMP/qa-metrics/bin/python"
        echo 'pymupdf==1.26.5 --hash=sha256:d58599479bc471d3ae56c3d68d9160d0b7de8a3bd40221ddc3a4eaae2d281b86' > "$RUNNER_TEMP/wheel.txt"
        "$py" -m pip install --only-binary=:all: --no-deps --require-hashes -r "$RUNNER_TEMP/wheel.txt"
        "$py" capture/measure_pdf.py "$DOGSC_UI_OUT" "$CONTROL_PRINT_DIR"
      fi
    fi
    diff -qr "$src/Sources" "$pkg/Sources"
    diff -qr "$src/Resources" "$pkg/Resources"
    cmp "$src/Package.swift" "$pkg/Package.swift"
    ;;
  *) exit 64 ;;
esac
test -z "$(git -C "$src" status --porcelain)"
echo 'Upstream untouched' > "$out/verified.txt"
