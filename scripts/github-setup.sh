#!/usr/bin/env bash
# Cria o repositorio no GitHub e envia o codigo. Rode na SUA maquina (nao no servidor).
# Autentique-se com `gh auth login` (navegador ou SSH). Nunca cole tokens em chats ou arquivos.
# Uso: ./scripts/github-setup.sh [nome-do-repo] [--private|--public]
set -euo pipefail
cd "$(dirname "$0")/.."
NAME=${1:-clinigraph}; VIS=${2:---private}
command -v git >/dev/null || { echo "Instale o git."; exit 1; }
[[ -d .git ]] || git init -q -b main
if ! git rev-parse HEAD >/dev/null 2>&1; then git add -A; git commit -q -m "CliniGraph 3D: versao inicial"; fi
if git remote get-url origin >/dev/null 2>&1; then
  echo "O remoto 'origin' ja existe ($(git remote get-url origin)); enviando."; git push -u origin HEAD; exit 0
fi
if command -v gh >/dev/null 2>&1; then
  gh auth status >/dev/null 2>&1 || { echo "Faca login primeiro: gh auth login"; exit 1; }
  gh repo create "$NAME" "$VIS" --source=. --remote=origin --push
  echo "Repositorio criado e enviado."
else
  cat <<TXT
O GitHub CLI (gh) nao esta instalado. Faca manualmente:
  1) Crie um repositorio VAZIO em https://github.com/new (sem README), de preferencia privado.
  2) git remote add origin git@github.com:SEU_USUARIO/$NAME.git
  3) git push -u origin main
TXT
fi
cat <<'TXT'

Proximos passos:
  - Versao para download: git tag v0.1.0 && git push origin v0.1.0   (o GitHub gera a release com o .zip e o instalador)
  - Instalar no VPS: veja docs/DEPLOY.md
TXT
