# Sourced by the scripts that sign Pawlaroid. Sets DEVELOPMENT_TEAM and the signing_settings to pass to xcodebuild.

if [[ -z "${DEVELOPMENT_TEAM:-}" ]]; then
  teams="$(defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null |
    sed -n 's/^ *teamID = "\{0,1\}\([A-Z0-9]*\)"\{0,1\};/\1/p' | sort -u)"
  if [[ -z "$teams" || "$teams" == *$'\n'* ]]; then
    echo "Couldn't pick one team from the accounts in Xcode. Set DEVELOPMENT_TEAM to your 10-character team ID, from developer.apple.com/account under Membership details." >&2
    exit 1
  fi
  DEVELOPMENT_TEAM="$teams"
fi

signing_settings=(DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM")
if [[ -n "${PAWLAROID_BUNDLE_ID:-}" ]]; then
  signing_settings+=(PRODUCT_BUNDLE_IDENTIFIER="$PAWLAROID_BUNDLE_ID")
fi
