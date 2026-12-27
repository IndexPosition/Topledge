#!/bin/zsh
# ./tools/rename.sh NewName: changes the name people see (app, documents, website). The bundle id stays app.stow.Stow, because
# macOS ties permissions and settings to it.
set -e
cd "${0:a:h}/.."
NEW=$1; OLD=$(plutil -extract CFBundleDisplayName raw Resources/Info.plist)
[[ "$NEW" =~ '^[A-Za-z][A-Za-z0-9]{1,30}$' ]] || { echo "Usage: tools/rename.sh NewName (letters and digits)"; exit 1; }
plutil -replace CFBundleDisplayName -string "$NEW" Resources/Info.plist
plutil -replace CFBundleName -string "$NEW" Resources/Info.plist
for f in README.md CHANGELOG.md CONTRIBUTING.md docs/*.md site/index.html .github/ISSUE_TEMPLATE/*.yml(N); do [ -f $f ] && perl -pi -e "s/(?<![\\w\\/.])$OLD(?![\\w\/]|\\.(?:log|app|dmg|sdef|entitlements)\\b)/$NEW/g; s/$OLD\\.app/$NEW.app/g; s/$OLD\\.dmg/$NEW.dmg/g" $f; done
echo "$OLD is now $NEW. Run ./build.sh --install"
