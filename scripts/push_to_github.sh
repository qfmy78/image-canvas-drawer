#!/usr/bin/env bash
# Create the repo on GitHub and push this checkout.
#
#   GH_TOKEN=ghp_xxx GH_OWNER=your-username ./scripts/push_to_github.sh [repo-name]
#
# Needs a token with the "repo" scope (classic) or Contents+Administration:write
# (fine-grained). The token is only used for the API call and the push URL.
set -euo pipefail

TOKEN="${GH_TOKEN:?set GH_TOKEN to a valid GitHub token}"
OWNER="${GH_OWNER:?set GH_OWNER to your GitHub username or org}"
REPO="${1:-image-canvas-drawer}"
API="https://api.github.com"

echo "== whoami =="
curl -sf -H "Authorization: Bearer $TOKEN" -H "User-Agent: image-canvas-drawer" "$API/user" > /tmp/gh_user.json \
	|| { echo "token rejected by GitHub (401) — generate a new one and retry"; exit 1; }
LOGIN=$(python3 -c 'import json;print(json.load(open("/tmp/gh_user.json"))["login"])')
echo "authenticated as $LOGIN"

echo "== create repo $OWNER/$REPO =="
if [ "$LOGIN" = "$OWNER" ]; then
	URL="$API/user/repos"
else
	URL="$API/orgs/$OWNER/repos"
fi
CODE=$(curl -s -o /tmp/gh_repo.json -w '%{http_code}' -X POST \
	-H "Authorization: Bearer $TOKEN" -H "User-Agent: image-canvas-drawer" \
	-H "Content-Type: application/json" \
	-d "{\"name\":\"$REPO\",\"description\":\"Roblox canvas auto-draw: image -> mouse strokes\",\"private\":false}" \
	"$URL")
case "$CODE" in
	201) echo "created" ;;
	422) echo "already exists, pushing into it" ;;
	*)   echo "create failed (HTTP $CODE):"; cat /tmp/gh_repo.json; exit 1 ;;
esac

echo "== push =="
git branch -M main
git remote remove origin 2>/dev/null || true
git remote add origin "https://x-access-token:$TOKEN@github.com/$OWNER/$REPO.git"
git push -u origin main --force

echo
echo "done: https://github.com/$OWNER/$REPO"
echo "loadstring: loadstring(game:HttpGet(\"https://raw.githubusercontent.com/$OWNER/$REPO/main/dist/image_canvas_drawer.lua\"))()"
