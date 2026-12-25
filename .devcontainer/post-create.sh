#!/usr/bin/env bash
# devcontainer を使えるように、権限、git、開発ツールを設定する。
#
# 目的
#   コンテナを作り直すたびに手作業で設定すると、抜けや、人による違いが出る。
#   作成時に自動で設定し、誰の環境も同じ状態にする。
#
# 全体の流れ
#
#   きっかけ: devcontainer の作成時に1回だけ（devcontainer.json の postCreateCommand）
#     1. ボリュームの所有者をそろえる
#     2. git を設定する（安全なディレクトリ、git フック）
#     3. 改行が CRLF のシェルスクリプトがあれば警告する
#     4. mise.toml に書かれたツールを入れる
#     5. Claude Code を入れる
#     6. 入ったツールの版を表示する
set -euo pipefail

cd "$(dirname "$0")/.."

# ボリュームの所有者を vscode ユーザーにそろえる（初回はルート所有で作られることがある）
sudo chown -R vscode:vscode /home/vscode/.claude /home/vscode/.config /home/vscode/.local/share

# Windows のフォルダをマウントすると、ファイルの所有者がコンテナのユーザーと異なるため、
# git が「dubious ownership」で止まる。このリポジトリを安全なディレクトリとして登録する
git config --global --add safe.directory "$PWD"

# git フック（.githooks/）を有効にする。main への直接 push と、種類のないコミットメッセージを止める
git config core.hooksPath .githooks

# 改行コードの確認：CRLF のシェルスクリプトがあれば警告する（.gitattributes 導入前に clone した場合など）
crlf_files=$(grep -rlI $'\r' --include='*.sh' --exclude-dir=node_modules . 2> /dev/null || true)
if [ -n "$crlf_files" ]; then
  echo "警告: 改行が CRLF のシェルスクリプトがあります。次のファイルを sed -i 's/\r$//' <ファイル名> で直してください"
  echo "$crlf_files"
fi

# mise.toml に書かれたバージョンのツールを入れる
~/.local/bin/mise trust
~/.local/bin/mise install

# Claude Code（ネイティブ版のインストーラー。Node.js に依存しない）
if ! command -v claude > /dev/null 2>&1; then
  curl -fsSL https://claude.ai/install.sh | bash
fi

echo "---- 入ったツールのバージョン ----"
~/.local/bin/mise run versions 2>&1
gh --version | head -1
claude --version || true
