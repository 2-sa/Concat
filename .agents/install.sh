#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# SPDX-FileCopyrightText: 2026 Jareer Abdullah
#
# Idempotent, non-interactive setup script for remote Linux development
# environments (invoked from .agents/environment.json).
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

# Allow non-interactive shells sourcing ~/.bashrc via BASH_ENV to see exports.
if [ -f "$HOME/.bashrc" ]; then
  sed -i '/case \$- in/,/esac/d' "$HOME/.bashrc" 2>/dev/null || true
else
  touch "$HOME/.bashrc"
fi

# System development libraries required by Slint, cpal, bindgen, whisper.cpp,
# GTK file dialogs, and Mesa lavapipe (software Vulkan for GPU parity tests).
apt_pkgs=(
  libfontconfig1-dev
  libfreetype-dev
  libxkbcommon-dev
  libgl1-mesa-dev
  libgtk-3-dev
  libasound2-dev
  libclang-dev
  cmake
  pkg-config
  unzip
  libvulkan1
  mesa-vulkan-drivers
)

missing_pkgs=()
for pkg in "${apt_pkgs[@]}"; do
  if ! dpkg -s "$pkg" >/dev/null 2>&1; then
    missing_pkgs+=("$pkg")
  fi
done

if [ "${#missing_pkgs[@]}" -gt 0 ]; then
  sudo apt-get update
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${missing_pkgs[@]}"
fi

# Pinned Rust toolchain from src/rust-toolchain.toml.
rust_channel=$(sed -n 's/^channel = "\(.*\)"/\1/p' "$repo_root/src/rust-toolchain.toml")
if [ -n "$rust_channel" ]; then
  rustup toolchain install "$rust_channel" --component rustfmt --component clippy
fi

# Prebuilt FFmpeg and ONNX Runtime libraries pinned in scripts/ci/deps.lock.
deps_dir="$HOME/.local/share/concat-deps"
mkdir -p "$deps_dir"

"$repo_root/scripts/ci/fetch.sh" ffmpeg-linux64 "$deps_dir/ffmpeg.tar.xz"
if [ ! -f "$deps_dir/ffmpeg-dev/include/libavcodec/avcodec.h" ]; then
  rm -rf "$deps_dir/ffmpeg-dev"
  mkdir -p "$deps_dir/ffmpeg-dev"
  tar -xf "$deps_dir/ffmpeg.tar.xz" -C "$deps_dir/ffmpeg-dev" --strip-components=1
fi

ort_version=$(sed -n 's/.*linux-x64).*version=\([^;[:space:]]*\).*/\1/p' "$repo_root/scripts/ci/onnxruntime.sh" | head -n 1)
ort_version=${ort_version:-1.28.0}
ort_stem="onnxruntime-linux-x64-$ort_version"
if [ ! -f "$deps_dir/$ort_stem/lib/libonnxruntime.so.$ort_version" ]; then
  (cd "$deps_dir" && "$repo_root/scripts/ci/onnxruntime.sh" linux-x64)
fi
ln -sf "libonnxruntime.so.$ort_version" "$deps_dir/$ort_stem/lib/libonnxruntime.so"

add_bashrc_line() {
  grep -qxF "$1" "$HOME/.bashrc" || echo "$1" >> "$HOME/.bashrc"
}

add_bashrc_line 'export FFMPEG_DIR="$HOME/.local/share/concat-deps/ffmpeg-dev"'
add_bashrc_line "export ORT_LIB_LOCATION=\"\$HOME/.local/share/concat-deps/$ort_stem/lib\""
add_bashrc_line 'export ORT_PREFER_DYNAMIC_LINK=1'
add_bashrc_line 'export LD_LIBRARY_PATH="$FFMPEG_DIR/lib:$ORT_LIB_LOCATION${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"'
