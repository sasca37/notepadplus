#!/bin/bash
# 새 버전을 배포한다: 앱 빌드 → GitHub 릴리스에 zip 업로드 → brew 탭(homebrew-tap)의 cask 갱신.
#   scripts/release.sh 1.1.0
# 필요한 것: gh 로그인(gh auth login), 커밋할 것 없는 깨끗한 main 브랜치.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "사용법: scripts/release.sh 1.2.3" >&2; exit 1; }
TAG="v$VERSION"
REPO="${REPO:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}"
OWNER="${REPO%%/*}"
TAP_REPO="${TAP_REPO:-$OWNER/homebrew-tap}"
ZIP="build/NotepadPlus-$VERSION.zip"

[ -z "$(git status --porcelain)" ] || { echo "커밋하지 않은 변경이 있습니다. 먼저 커밋하세요." >&2; exit 1; }
[ "$(git rev-parse --abbrev-ref HEAD)" = "main" ] || { echo "main 브랜치에서 실행하세요." >&2; exit 1; }
if git rev-parse "$TAG" >/dev/null 2>&1; then echo "$TAG 태그가 이미 있습니다." >&2; exit 1; fi

echo "▶ 빌드 $VERSION"
VERSION="$VERSION" scripts/build-app.sh --universal

echo "▶ zip"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent build/NotepadPlus.app "$ZIP"
SHA="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
echo "   $ZIP  sha256=$SHA"

echo "▶ GitHub 릴리스 $TAG"
git push origin main
git tag -a "$TAG" -m "NotepadPlus $VERSION"
git push origin "$TAG"
gh release create "$TAG" "$ZIP" --repo "$REPO" --title "NotepadPlus $VERSION" \
  --notes "설치: \`brew trust --cask $OWNER/tap/notepadplus && brew install --cask $OWNER/tap/notepadplus\`  /  업데이트: \`brew upgrade --cask notepadplus\`"

echo "▶ brew 탭 갱신 ($TAP_REPO)"
TAP_DIR="build/homebrew-tap"
rm -rf "$TAP_DIR"
gh repo clone "$TAP_REPO" "$TAP_DIR" -- --quiet
mkdir -p "$TAP_DIR/Casks"
sed -e "s/@VERSION@/$VERSION/g" -e "s/@SHA256@/$SHA/g" -e "s#@REPO@#$REPO#g" \
  packaging/notepadplus.rb.template > "$TAP_DIR/Casks/notepadplus.rb"
if ! grep -q "notepadplus" "$TAP_DIR/README.md" 2>/dev/null; then
  printf '\n[NotepadPlus](https://github.com/%s) — Notepad++ 스타일 편집기 (한글 입력, 탭 복원)\n\n```\nbrew trust --cask %s/tap/notepadplus\nbrew install --cask %s/tap/notepadplus\n```\n' \
    "$REPO" "$OWNER" "$OWNER" >> "$TAP_DIR/README.md"
fi
git -C "$TAP_DIR" add Casks/notepadplus.rb README.md
git -C "$TAP_DIR" commit --quiet -m "notepadplus $VERSION"
git -C "$TAP_DIR" push --quiet origin HEAD

echo "▶ 완료: brew install --cask $OWNER/tap/notepadplus  (이미 설치했다면 brew upgrade --cask notepadplus)"
