#!/bin/bash
set -euo pipefail

OS_NAME=$(uname -s | tr '[:upper:]' '[:lower:]')
ARCH=$(uname -m | tr '[:upper:]' '[:lower:]')
FILE_NAME="verne-${OS_NAME}-${ARCH}"
BIN_FOLDER="bin"

echo "Building verne for ${OS_NAME}/${ARCH} as ${FILE_NAME}..."
mkdir -p "${BIN_FOLDER}"
v -prod -o "${BIN_FOLDER}/${FILE_NAME}" src/

# The checksum files are downloaded next to the binary: they must hold its name only.
cd "${BIN_FOLDER}"
(shasum -a 512 "${FILE_NAME}" 2>/dev/null || sha512sum "${FILE_NAME}") > "${FILE_NAME}.sha512"
(shasum -a 256 "${FILE_NAME}" 2>/dev/null || sha256sum "${FILE_NAME}") > "${FILE_NAME}.sha256"
