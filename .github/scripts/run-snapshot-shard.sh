#!/bin/bash
set -euo pipefail

if [[ $# != 4 || ( "$2" != 0 && "$2" != 1 ) ]]; then
  echo "Usage: $0 <simulator-id> <0|1> <built-products-dir> <output-dir>" >&2
  exit 2
fi

destination="platform=iOS Simulator,id=$1,OS=27.0"
shard="$2"
test_run=( "$3"/*.xctestrun )
output="$4"
if [[ ${#test_run[@]} != 1 || ! -f "${test_run[0]}" ]]; then
  echo "Expected exactly one xctestrun file in $3." >&2
  exit 1
fi
mkdir -p "$output"

xcodebuild test-without-building -xctestrun "${test_run[0]}" -destination "$destination" \
  -only-testing:AuraTests -enumerate-tests -test-enumeration-style flat -test-enumeration-format json \
  -test-enumeration-output-path "$output/enumeration.json" -parallel-testing-enabled NO

python3 .github/scripts/snapshot_shards.py plan "$output/enumeration.json" \
  .github/ios-snapshot-durations.json "$shard" "$output/plan.json"
jq -r '.filters[]' "$output/plan.json" > "$output/filters.txt"
filters=()
while IFS= read -r filter; do
  filters+=("-only-testing:$filter")
done < "$output/filters.txt"

xcodebuild test-without-building -xctestrun "${test_run[0]}" -destination "$destination" \
  "${filters[@]}" -jobs 4 -parallel-testing-enabled NO -resultBundlePath "$output/tests.xcresult"
xcrun xcresulttool get test-results tests --path "$output/tests.xcresult" > "$output/results.json"
python3 .github/scripts/snapshot_shards.py verify "$output/plan.json" \
  "$output/results.json" "$output/receipt-$shard.json"
