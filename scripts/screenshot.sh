#!/bin/zsh
# Capture a screen of the app on the iOS simulator through its launch-argument dev routes.
#
#   scripts/screenshot.sh Welcome out.png [--theme=light|dark] [--state=<state>]
#       [--settle=5] [--device="iPhone 17 Pro"] [--no-build]
#       [--dynamic-type=<size>] [--app-appearance] [--rest-day] [--cloud=connected] [--increase-contrast] [--reduce-transparency] [--scroll-anchor=bottom]
#       [--record=<seconds>] [--reduce-motion]  (also writes <out>.mp4 from just before launch until <seconds> after it)
#       [--arg=<launch argument>]... (extra DEBUG launch arguments, e.g. --arg=-editMeal)
#   scripts/screenshot.sh --matrix screenshots/proof --screens=Welcome,Dashboard [--themes=light,dark] [...]
#
# Screens: Welcome AppLoading Gender BirthYear Body Activity Goal GoalValidation ProgressProjection Summary Ready
#          Dashboard Calendar Profile CameraCapture ScanProcessing ScanResult ManualEntry MealDetail EditProfile Settings
#          FoodTypo FoodLocalList FoodVagueList FoodNoProvider FoodCameraPlate FoodCameraDetected FoodTypeNumber
#          FoodLocalEdit FoodLocalPortion FoodGapReview (local drafts, explicit fragment review and camera fixtures)
#          FoodSearch FoodResults FoodPortion FoodBasket FoodBasketReview RecipeShelf RecipeEditor FoodMealDetail (food bank, over the bundled bank and a dev diary)
#          DescribeMeal DescribeReview DescribePartReview ScanConsent ScanReviewPhoto ScanChangeMatch ScanItem (offline review fixtures; --analysis=apple for Apple)
#          BarcodeEntry BarcodeScan BarcodeFound BarcodeNotFound LabelRead LabelScan CreateFood (offline Open Food Facts
#          and label OCR fixtures; the scanner covers draw a fixture frame; --state=error shows offline)
#          Training Workout WorkoutHistory WorkoutDetail Routine RoutineEditor ExerciseLibrary WorkoutFinish WorkoutTimed
#          TrainingExercise WorkoutEditor WorkoutFinishClimb WorkoutReorder WorkoutTime WorkoutKeyboard (training fixtures over a throwaway diary)
#          DashboardSix TodayUndo TodayError TodayRefresh TodayRefreshLong TodayNutrients TodayCopyMove PastEnd WorkoutLoad WorkoutComparison (face-lift proofs)
#          ProfileWeight (the weigh-in sheet). Settings pages: SettingsProvider SettingsBackups MacroFactorReview
#          SettingsPrivacy SettingsDiagnostics SettingsAbout Licences PrivacyPolicy Terms
set -euo pipefail
script_path=${0:A}
usage() {
  sed -n '2,17p' "$script_path" | sed 's/^# *//'
}
fail() { print -u2 -- "$*"; exit 2; }
# Validate before building or changing the simulator. A misspelled route would
# otherwise launch the real diary and produce a misleading screenshot.
validate_screen() {
  case "$1" in
    TodayUndo|TodayError|TodayRefresh|TodayRefreshLong|TodayNutrients|TodayCopyMove|PastEnd) ;;
    BakerPlus|BakerPlusActive|Primitives|PrivacyPolicy|Terms|CalendarGaps|GoalClamp|GoalPace|ProfileSuggested|ProfileNoWeight|ProfileSuggestedNoWeight|ProfileMaths|ProfileTrend|ProfileDiary|ProfileMathsWorking|ProfileNoWeightTrend|ProfilePace|ProfilePaceEdit|ProfileWeight|SettingsPrivacy|SettingsProvider|SettingsBackups|SettingsDiagnostics|MacroFactorReview|SettingsAbout|Licences|DashboardSix|TodaySample|TodayOver|PastSample|CalendarSample|Welcome|Gender|BirthYear|Body|Activity|Goal|GoalValidation|ProgressProjection|Summary|Dashboard|Calendar|Profile|CameraCapture|ScanProcessing|ScanResult|ManualEntry|MealDetail|EditProfile|Settings|History|AppLoading|Ready|GoalValidationNoPace|BodyFromApp) ;;
    FoodReviewedList|FoodCameraDraft|FoodLocalEdit|FoodLocalPortion|FoodGapReview|FoodTypo|FoodLocalList|FoodVagueList|FoodNoProvider|FoodCameraPlate|FoodCameraDetected|FoodTypeNumber|FoodSearch|FoodResults|FoodPortion|FoodBasket|FoodBasketReview|FoodBasketCrossing|RecipeShelf|RecipeEditor|FoodMealDetail) ;;
    DescribeMeal|DescribeReview|DescribePartReview|ScanChangeMatch|ScanItem|ScanConsent|ScanReviewPhoto) ;;
    Training|Workout|WorkoutProgress|WorkoutFinished|WorkoutRest|WorkoutAll|WorkoutComparison|WorkoutLoad|LoadBreakdown|WorkoutHistory|WorkoutDetail|Routine|RoutineEditor|ExerciseLibrary|WorkoutFinish|WorkoutFinishClimb|WorkoutTimed|TrainingExercise|WorkoutEditor|WorkoutEditorNoHistory|RoutineEditorNoHistory|RoutineEditorOpenSession|ExercisePicker|WorkoutReorder|WorkoutTime|WorkoutKeyboard) ;;
    BarcodeWaiting|BarcodeEntry|BarcodeScan|BarcodeFound|BarcodeNotFound|LabelRead|LabelScan|CreateFood) ;;
    *) fail "Unsupported screen: $1";;
  esac
}
validate_theme() { [[ $1 == light || $1 == dark ]] || fail "Unsupported theme: $1"; }
cd "$(dirname "$0")/.."
BUNDLE_ID="${BAKER_BUNDLE_ID:-dev.brandraft.baker}"
APP=app/.derivedData/Build/Products/Debug-iphonesimulator/baker.app
theme=light state="" settle=5 device="iPhone 17 Pro" build=1 matrix="" screens="" themes=""
app_appearance=0 rest_day=0 analysis="" cloud="" dyn="" contrast=0 transparency=0 motion=0 anchor="" screen="" out="" record=""
launch_args=()
while (( $# )); do
  arg=$1
  shift
  case "$arg" in
    --theme=*) theme="${arg#*=}";; --state=*) state="${arg#*=}";;
    --settle=*) settle="${arg#*=}";; --device=*) device="${arg#*=}";; --no-build) build=0;;
    --help|-h) usage; exit 0;;
    --matrix) (( $# )) || fail "--matrix needs a directory"; matrix=$1; shift;;
    --matrix=*) matrix="${arg#*=}";; --screens=*) screens="${arg#*=}";; --themes=*) themes="${arg#*=}";;
    --analysis=*) analysis="${arg#*=}"; [[ $analysis == apple || $analysis == cloud ]] || fail "Unsupported analysis: $analysis";;
    --cloud=*) cloud="${arg#*=}"; [[ $cloud == connected ]] || fail "Unsupported cloud state: $cloud";;
    --app-appearance) app_appearance=1;; --rest-day) rest_day=1;;
    --dynamic-type=*) dyn="${arg#*=}";; --increase-contrast) contrast=1;; --reduce-transparency) transparency=1;; --reduce-motion) motion=1;;
    --scroll-anchor=*) anchor="${arg#*=}";;
    --record=*) record="${arg#*=}";;
    --arg=*) launch_args+=("${arg#*=}");;
    --*) echo "unknown option $arg" >&2; exit 2;;
    *) if [[ -z "$screen" ]]; then screen="$arg"; elif [[ -z "$out" ]]; then out="$arg"; else echo "unexpected $arg" >&2; exit 2; fi;;
  esac
done
if [[ -n $matrix ]]; then
  [[ -z $screen && -z $out ]] || fail "Do not combine --matrix with positional arguments"
  [[ -n $screens ]] || fail "--matrix needs --screens"
  for s in ${(s:,:)screens}; do validate_screen "$s"; done
  for t in ${(s:,:)${themes:-light,dark}}; do validate_theme "$t"; done
else
  [[ -n $screen && -n $out ]] || { usage >&2; exit 2; }
  [[ -z $screens && -z $themes ]] || fail "--screens and --themes require --matrix"
  validate_screen "$screen"
fi
validate_theme "$theme"
[[ $settle =~ '^[0-9]+([.][0-9]+)?$' ]] || fail "--settle must be a nonnegative number"
[[ -z $record || $record =~ '^[0-9]+([.][0-9]+)?$' ]] || fail "--record must be a number of seconds"
[[ -z $anchor || $anchor == bottom || $anchor == working || $anchor == validation ]] || fail "--scroll-anchor supports bottom, working or validation"
case "$state" in
  gallery|motion|specimen|controls|field|groups|switches|segments) [[ $screen == Primitives ]] || fail "This state needs Primitives";;
  ""|empty|first-entry|populated|selected-previous-day|permission-denied|camera-unavailable|camera-ready|capturing|camera-failed|validating|loading|error|submitting|failed|success) ;;
  *) fail "Unsupported state: $state";;
esac
# App route names differ from simctl's content-size category names.
case "${dyn:-large}" in
  xsmall|x-small|extra-small) dyn=xSmall; content_size=extra-small;;
  small|medium|large) content_size=${dyn:-large};;
  xlarge|x-large|extra-large) dyn=xLarge; content_size=extra-large;;
  xxlarge|xx-large|extra-extra-large) dyn=xxLarge; content_size=extra-extra-large;;
  xxxlarge|xxx-large|extra-extra-extra-large) dyn=xxxLarge; content_size=extra-extra-extra-large;;
  accessibility1|accessibility-1|accessibility-medium) dyn=accessibility1; content_size=accessibility-medium;;
  accessibility2|accessibility-2|accessibility-large) dyn=accessibility2; content_size=accessibility-large;;
  accessibility3|accessibility-3|accessibility-extra-large) dyn=accessibility3; content_size=accessibility-extra-large;;
  accessibility4|accessibility-4|accessibility-extra-extra-large) dyn=accessibility4; content_size=accessibility-extra-extra-large;;
  accessibility5|accessibility-5|accessibility-extra-extra-extra-large) dyn=accessibility5; content_size=accessibility-extra-extra-extra-large;;
  *) fail "Unsupported Dynamic Type size: $dyn";;
esac
# UIKit (bar titles, bar buttons, native segments) reads the system category at launch, not
# SwiftUI's override, so pass the same size as a real system content-size category too.
case "$content_size" in
  extra-small) uikit_size=XS;; small) uikit_size=S;; medium) uikit_size=M;; large) uikit_size=L;;
  extra-large) uikit_size=XL;; extra-extra-large) uikit_size=XXL;; extra-extra-extra-large) uikit_size=XXXL;;
  accessibility-medium) uikit_size=AccessibilityM;; accessibility-large) uikit_size=AccessibilityL;;
  accessibility-extra-large) uikit_size=AccessibilityXL;; accessibility-extra-extra-large) uikit_size=AccessibilityXXL;;
  accessibility-extra-extra-extra-large) uikit_size=AccessibilityXXXL;;
esac
udid=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
matches = [x for devices in json.load(sys.stdin)["devices"].values() for x in devices if x["name"] == sys.argv[1] or x["udid"] == sys.argv[1]]
if len(matches) != 1:
    sys.exit("Choose a unique available simulator name or UDID with --device")
print(matches[0]["udid"])
' "$device")
if (( build )); then
  xcodebuild -project app/Baker.xcodeproj -scheme BakerNative -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath app/.derivedData build -quiet
fi
[[ -d $APP ]] || fail "Debug app missing; run without --no-build"
xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b >/dev/null
restore_ui() {
  xcrun simctl ui "$udid" content_size "$previous_size" >/dev/null 2>&1 || true
  xcrun simctl ui "$udid" increase_contrast "$previous_contrast" >/dev/null 2>&1 || true
  xcrun simctl ui "$udid" appearance "$previous_appearance" >/dev/null 2>&1 || true
  if [[ -n $previous_transparency ]]; then
    local restored_transparency=NO
    [[ $previous_transparency == 1 ]] && restored_transparency=YES
    xcrun simctl spawn "$udid" defaults write com.apple.Accessibility ReduceTransparencyEnabled -bool "$restored_transparency" >/dev/null 2>&1 || true
  else
    xcrun simctl spawn "$udid" defaults delete com.apple.Accessibility ReduceTransparencyEnabled >/dev/null 2>&1 || true
  fi
  if [[ -n $previous_motion ]]; then
    xcrun simctl spawn "$udid" defaults write com.apple.Accessibility ReduceMotionEnabled -bool $([[ $previous_motion == 1 ]] && echo YES || echo NO) >/dev/null 2>&1 || true
  else
    xcrun simctl spawn "$udid" defaults delete com.apple.Accessibility ReduceMotionEnabled >/dev/null 2>&1 || true
  fi
}
# Dev routes supply SwiftUI appearance and text size to the app and its sheets.
# The default also exercises the system preferences and restores them on exit.
(( app_appearance && motion )) && fail "--reduce-motion needs the system preferences; drop --app-appearance"
if (( ! app_appearance )); then
  previous_size=$(xcrun simctl ui "$udid" content_size)
  previous_contrast=$(xcrun simctl ui "$udid" increase_contrast)
  previous_appearance=$(xcrun simctl ui "$udid" appearance)
  previous_transparency=$(xcrun simctl spawn "$udid" defaults read com.apple.Accessibility ReduceTransparencyEnabled 2>/dev/null || true)
  previous_motion=$(xcrun simctl spawn "$udid" defaults read com.apple.Accessibility ReduceMotionEnabled 2>/dev/null || true)
  trap restore_ui EXIT
  xcrun simctl ui "$udid" content_size "$content_size" >/dev/null
  xcrun simctl ui "$udid" increase_contrast $([[ $contrast == 1 ]] && echo enabled || echo disabled) >/dev/null
  xcrun simctl spawn "$udid" defaults write com.apple.Accessibility ReduceTransparencyEnabled -bool $([[ $transparency == 1 ]] && echo YES || echo NO)
  xcrun simctl spawn "$udid" defaults write com.apple.Accessibility ReduceMotionEnabled -bool $([[ $motion == 1 ]] && echo YES || echo NO)
fi
xcrun simctl install "$udid" "$APP"
xcrun simctl privacy "$udid" grant camera "$BUNDLE_ID" >/dev/null 2>&1 || true

capture() { # screen theme out
  local s=$1 t=$2 o=$3
  local fixture_state=$state
  local -a extra; extra=()
  if [[ $s == BarcodeWaiting ]]; then s=BarcodeScan; extra+=(-proofWaitingBarcode); fi
  case "$s" in
    TodayUndo) s=TodaySample; fixture_state=populated; extra+=(-feTodaySaved);;
    TodayError) s=Dashboard; fixture_state=error;;
    TodayNutrients) s=NutrientsSample; fixture_state=${state:-populated}; extra+=(-feTodayNutrients);;
    TodayCopyMove) s=TodaySample; fixture_state=populated; extra+=(-feTodayDestination);;
    TodayRefresh) s=TodaySample; fixture_state=populated; extra+=(-feTodayRefreshFailed);;
    TodayRefreshLong) s=DashboardSix; fixture_state=populated; extra+=(-feTodayRefreshFailed);;
    PastEnd) s=PastSample; fixture_state=populated; extra+=(-feTodayScrollEnd);;
  esac
  # Today with no Training card, to match a rest-day reference.
  if [[ $rest_day == 1 && $s == Dashboard ]]; then extra+=(-feTodayRestDay); fi
  [[ $analysis == apple ]] && extra+=(-applePhotoAnalysis)
  [[ $analysis == cloud ]] && extra+=(-cloudPhotoAnalysis)
  [[ $cloud == connected ]] && extra+=(-plusActive)
  [[ -n $fixture_state ]] && extra+=(-state "$fixture_state"); [[ -n $dyn ]] && extra+=(-dynamicType "$dyn")
  extra+=(-UIPreferredContentSizeCategoryName "UICTContentSizeCategory$uikit_size")
  (( contrast )) && extra+=(-increaseContrast YES); (( transparency )) && extra+=(-reduceTransparency YES)
  [[ -n $anchor ]] && extra+=(-scrollAnchor "$anchor")
  extra+=("${launch_args[@]}")
  if (( ! app_appearance )); then xcrun simctl ui "$udid" appearance "$t" >/dev/null; fi
  local recorder=""
  if [[ -n $record ]]; then
    mkdir -p "$(dirname "$o")"
    xcrun simctl io "$udid" recordVideo --codec=h264 --force "${o%.png}.mp4" >/dev/null 2>&1 &
    recorder=$!; sleep 1
  fi
  xcrun simctl launch --terminate-running-process "$udid" "$BUNDLE_ID" -devScreen "$s" -theme "$t" \
    -AppleLanguages "(en)" -AppleLocale en_US -ApplePersistenceIgnoreState YES "${extra[@]}" >/dev/null
  if [[ -n $recorder ]]; then
    sleep "$record"; kill -INT $recorder; wait $recorder 2>/dev/null; echo "Saved ${o%.png}.mp4"
  fi
  sleep "$settle"; mkdir -p "$(dirname "$o")"
  # Normalize status-bar metadata after each route settles. Capture the unmasked
  # framebuffer explicitly: CoreSimulator's default mask policy can intermittently
  # include the empty hardware island (seen on Summary and GoalValidation).
  xcrun simctl status_bar "$udid" override --time "9:41" --dataNetwork wifi \
    --wifiMode active --wifiBars 3 --batteryState charged --batteryLevel 100

  xcrun simctl io "$udid" screenshot --mask=ignored "$o" >/dev/null 2>&1 && echo "Saved $o"
}
if [[ -n $matrix ]]; then
  for s in ${(s:,:)screens}; do for t in ${(s:,:)${themes:-light,dark}}; do
    capture "$s" "$t" "$matrix/$s-$t.png"
  done; done
else
  capture "$screen" "$theme" "$out"
fi
