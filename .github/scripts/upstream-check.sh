#!/usr/bin/env bash
# 上流 welaika/wordmove に、このフォークにまだ無い変更が出ていないかを確かめる。
# .github/workflows/upstream-check.yml から呼ばれる。手元でも実行できる(gh と jq と curl が要る)。
#
# 見るもの:
#   - 上流の GitHub のタグのうち、このフォークに無いもの(名前とコミットの組で比べる)
#   - 上流の master のうち、このフォークの master に入っていないコミット
#   - RubyGems の最新の版のうち、上流のタグに無いもの(タグを打たずに公開されたとき)
# 版の大小では比べない。上流には v6.0.0.alpha 系のタグがあり、このフォークは 5 系なので、
# 大小で比べると、あとから出た 5.2.3 のような修正版を見落とす。
#
# 同じ変更の Issue は二度立てない。ラベル upstream-check の付いた Issue を、開閉を問わず
# 本文の目印(<!-- upstream-check: 種類:値 -->)で探すので、題名を変えても閉じても重複しない。
#
# 環境変数:
#   GH_TOKEN      gh が使うトークン(Actions では GITHUB_TOKEN)
#   REPO          このフォーク。Issue もここに立てる(既定 annrie/wordmove)
#   ASSIGNEE      Issue の担当者(既定 annrie)。担当になると、Watch の設定に関係なく通知の対象になる
#   DRY_RUN=1     Issue もラベルも作らずに、立てる内容を表示するだけにする
set -euo pipefail

# 題名を文字の途中で切らないように UTF-8 にする(macOS の古い版には C.UTF-8 が無い)
if locale -a | grep -ixE 'C\.UTF-?8' >/dev/null; then export LC_ALL=C.UTF-8; else export LC_ALL=en_US.UTF-8; fi

UPSTREAM="welaika/wordmove"
GEM="wordmove"
REPO="${REPO:-annrie/wordmove}"
ASSIGNEE="${ASSIGNEE:-annrie}"
DRY_RUN="${DRY_RUN:-0}"
LABEL="upstream-check"
# 外から来た値を題名や本文に入れる前に、この形かどうかを確かめる
NAME_RE='^[0-9A-Za-z._/-]+$'

fail() {
	echo "::error::$1(理由は直前のログ)"
	exit 1
}

tags_of() {
	gh api --paginate "repos/$1/tags?per_page=100" --jq '.[] | "\(.name) \(.commit.sha)"'
}

UP_TAGS=$(tags_of "${UPSTREAM}") || fail "上流のタグを取得できませんでした"
FORK_TAGS=$(tags_of "${REPO}") || fail "このフォークのタグを取得できませんでした"
[ -n "${UP_TAGS}" ] || fail "上流のタグが 1 つもありません"

# compare の base は、上流から見たこのフォークの master(所有者:ブランチ)
COMPARE=$(gh api "repos/${UPSTREAM}/compare/${REPO%%/*}:master...master" \
	--jq '"\(.ahead_by) \(.commits[-1].sha // "")"') || fail "上流の master と比べられませんでした"
AHEAD="${COMPARE%% *}"
HEAD_SHA="${COMPARE#* }"
[[ "${AHEAD}" =~ ^[0-9]+$ ]] || fail "上流の master との差を読めませんでした: '${COMPARE}'"

GEM_JSON=$(curl -fsS --retry 3 --max-time 30 "https://rubygems.org/api/v1/versions/${GEM}.json") ||
	fail "RubyGems の情報を取得できませんでした"
GEM_LATEST=$(printf '%s' "${GEM_JSON}" | jq -r 'max_by(.created_at).number // empty') ||
	fail "RubyGems の応答を読めませんでした"
[[ "${GEM_LATEST}" =~ ${NAME_RE} ]] || fail "RubyGems の版を読めませんでした: '${GEM_LATEST}'"

echo "上流のタグ: $(printf '%s\n' "${UP_TAGS}" | wc -l | tr -d ' ') 件 / master の未取り込み: ${AHEAD} 件 / RubyGems の最新: ${GEM_LATEST}"

# 立てたことのある Issue の本文。目印を探すのに使う
SEEN=$(gh issue list --repo "${REPO}" --state all --label "${LABEL}" --limit 500 --json body --jq '.[].body') ||
	fail "これまでの Issue を取得できませんでした"

ITEMS=""
MARKERS=""
TITLES=""
add() { # 目印 題名に出す名前 本文の 1 行
	local marker="<!-- upstream-check: $1 -->"
	if grep -qF -- "${marker}" <<<"${SEEN}"; then
		echo "$2 の Issue は既にあるので、新しくは立てません。"
		return
	fi
	MARKERS="${MARKERS}${marker}"$'\n'
	TITLES="${TITLES:+${TITLES}、}$2"
	ITEMS="${ITEMS}$3"$'\n'
}

while read -r name sha; do
	[[ "${name}" =~ ${NAME_RE} ]] || fail "上流のタグの名前が想定外の形です: '${name}'"
	if ! grep -qxF -- "${name} ${sha}" <<<"${FORK_TAGS}"; then
		add "tag:${name}@${sha}" "${name}" \
			"- 新しいタグ \`${name}\`: https://github.com/${UPSTREAM}/releases/tag/${name} (コミット https://github.com/${UPSTREAM}/commit/${sha} )"
	fi
done <<<"${UP_TAGS}"

if [ "${AHEAD}" -gt 0 ]; then
	[[ "${HEAD_SHA}" =~ ^[0-9a-f]{40}$ ]] || fail "上流の master のコミットを読めませんでした: '${COMPARE}'"
	add "master:${HEAD_SHA}" "master のコミット ${AHEAD} 件" \
		"- \`master\` に未取り込みのコミットが ${AHEAD} 件: https://github.com/${UPSTREAM}/compare/${REPO%%/*}:master...master"
fi

if ! grep -qE "^v?${GEM_LATEST//./\\.} " <<<"${UP_TAGS}"; then
	add "gem:${GEM_LATEST}" "RubyGems ${GEM_LATEST}" \
		"- RubyGems の \`${GEM_LATEST}\`(上流の GitHub にタグが無い): https://rubygems.org/gems/${GEM}/versions/${GEM_LATEST}"
fi

if [ -z "${ITEMS}" ]; then
	echo "上流に、知らせていない変更はありません。"
	exit 0
fi

TITLE="上流 wordmove に変更があります: ${TITLES}"
# GitHub の題名は 256 文字まで
[ "${#TITLE}" -le 200 ] || TITLE="${TITLE:0:199}…"

BODY=$(
	cat <<EOF
上流 ${UPSTREAM} に、このフォークにまだ無い変更があります。

${ITEMS}
## 確かめること

- [ ] 差分を読み、このフォーク(5 系)にも当てはまる修正かどうかを確かめる(v6 系はコードの作りが違う)
- [ ] 当てはまるなら develop で移植し、\`bundle exec rake\` を通す
- [ ] 版を上げて CHANGELOG を書き(日英)、develop を master へマージする

取り込まないと決めたときは、理由を書いて閉じてください。閉じた変更の Issue は、もう立ちません。

この Issue は .github/workflows/upstream-check.yml が立てました。

${MARKERS}
EOF
)

if [ "${DRY_RUN}" = "1" ]; then
	echo "[dry-run] 次の Issue を立てます: ${TITLE}(担当: ${ASSIGNEE})"
	echo "${BODY}"
	exit 0
fi

# 既にあれば作り直さない(--force は色と説明を上書きするだけ)
gh label create "${LABEL}" --repo "${REPO}" --force \
	--color "c5def5" --description "上流 wordmove の新しい変更(upstream-check.yml が立てる)" >/dev/null
URL=$(gh issue create --repo "${REPO}" --title "${TITLE}" --label "${LABEL}" --body "${BODY}")
echo "::notice::${TITLE} ${URL}"

# 権限の無い担当者を指定しても API は成功を返すので、応答に入っているかまで確かめる。
# 付けられなければジョブを失敗させる(Issue は残る。定期実行の失敗はメールで届くので、気づける)
ASSIGNED=$(gh api -X POST "repos/${REPO}/issues/${URL##*/}/assignees" -f "assignees[]=${ASSIGNEE}" --jq '.assignees[].login' || true)
if ! grep -qixF -- "${ASSIGNEE}" <<<"${ASSIGNED}"; then
	echo "::error::Issue の担当者に ${ASSIGNEE} を付けられませんでした。Issue は立っています: ${URL}"
	exit 1
fi
echo "担当者を ${ASSIGNEE} にしました。"
