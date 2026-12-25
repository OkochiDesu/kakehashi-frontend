# 人間用の devcontainer。将来 AI（GitHub Actions）でも同じ Dockerfile を使う前提で、
# 個人の設定は入れない（個人の設定は VS Code の dotfiles 機能などで入れる）。
FROM mcr.microsoft.com/devcontainers/base:ubuntu-24.04

# OS のパッケージ。開発ツール本体（Node.js と pnpm）は mise で入れる
RUN apt-get update \
    && apt-get install -y --no-install-recommends jq unzip \
    && rm -rf /var/lib/apt/lists/*

USER vscode

# mise（ツールのバージョン管理）を入れ、シェル起動時に有効にする
RUN curl -fsSL https://mise.run | sh \
    && echo 'eval "$(~/.local/bin/mise activate bash)"' >> ~/.bashrc \
    && echo 'eval "$(~/.local/bin/mise activate zsh)"' >> ~/.zshrc
