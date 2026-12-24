#!/usr/bin/env bash
set -euo pipefail

REPO_URL="https://github.com/peteispete/File-cleaner.git"
ZIP_URL="https://github.com/peteispete/File-cleaner/archive/refs/heads/master.zip"
INSTALL_DIR="${HOME}/File-cleaner"

echo "Installing File-cleaner to: ${INSTALL_DIR}"

if command -v git >/dev/null 2>&1; then
  if [ -d "${INSTALL_DIR}/.git" ]; then
    echo "Existing git repository found. Pulling latest changes..."
    git -C "${INSTALL_DIR}" pull
  elif [ -d "${INSTALL_DIR}" ]; then
    BACKUP_DIR="${INSTALL_DIR}_backup_$(date +%Y%m%d_%H%M%S)"
    echo "Folder already exists (not a git repo). Backing up to ${BACKUP_DIR}..."
    mv "${INSTALL_DIR}" "${BACKUP_DIR}"
    git clone "${REPO_URL}" "${INSTALL_DIR}"
  else
    git clone "${REPO_URL}" "${INSTALL_DIR}"
  fi
else
  echo "git not found. Downloading ZIP archive instead..."
  TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "${TMP_DIR}"' EXIT

  curl -fsSL "${ZIP_URL}" -o "${TMP_DIR}/file-cleaner.zip"
  if command -v unzip >/dev/null 2>&1; then
    unzip -q "${TMP_DIR}/file-cleaner.zip" -d "${TMP_DIR}/extract"
  else
    echo "Error: neither 'git' nor 'unzip' is installed." >&2
    exit 1
  fi

  EXTRACTED_DIR="$(find "${TMP_DIR}/extract" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
  if [ -z "${EXTRACTED_DIR}" ]; then
    echo "Error: could not find extracted repository folder." >&2
    exit 1
  fi

  if [ -d "${INSTALL_DIR}" ]; then
    BACKUP_DIR="${INSTALL_DIR}_backup_$(date +%Y%m%d_%H%M%S)"
    echo "Folder already exists. Backing up to ${BACKUP_DIR}..."
    mv "${INSTALL_DIR}" "${BACKUP_DIR}"
  fi

  mv "${EXTRACTED_DIR}" "${INSTALL_DIR}"
fi

echo ""
echo "Installation complete!"
echo "Files are in: ${INSTALL_DIR}"

MAIN_SCRIPT="${INSTALL_DIR}/File cleaner.ps1"
if [ -f "${MAIN_SCRIPT}" ]; then
  if command -v pwsh >/dev/null 2>&1; then
    echo "Run it with: pwsh -File \"${MAIN_SCRIPT}\""
  elif command -v powershell.exe >/dev/null 2>&1; then
    echo "Run it with: powershell.exe -ExecutionPolicy Bypass -File \"${MAIN_SCRIPT}\""
  else
    echo "Note: 'File cleaner.ps1' uses Windows Forms (System.Windows.Forms) and requires Windows PowerShell."
  fi
fi
