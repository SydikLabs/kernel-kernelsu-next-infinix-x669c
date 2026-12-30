#!/bin/bash
set +e

echo "=== Install dependensi ==="
sudo apt-get update
sudo apt-get install -y bc bison build-essential flex git libssl-dev libelf-dev \
  zip unzip wget python3 rsync cpio kmod p7zip-full \
  gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu clang lld llvm

echo "=== Ambil boot.img stok ==="
wget -q -O stock_boot.img "https://files.catbox.moe/epojh0.img"
test -s stock_boot.img || { echo "stock_boot.img gagal diunduh"; exit 1; }

echo "=== Clone kernel source ==="
rm -rf ksrc
git clone --depth=1 https://github.com/InnovaTexProject/kernel-source-infinix-x669c.git ksrc
test -f ksrc/Makefile || { echo "ksrc/Makefile tidak ada"; exit 1; }

echo "=== Lengkapi file hilang dari vanilla 4.19.325 ==="
wget -q https://cdn.kernel.org/pub/linux/kernel/v4.x/linux-4.19.325.tar.xz
tar -xf linux-4.19.325.tar.xz
rsync -a --ignore-existing linux-4.19.325/ ksrc/
rm -rf linux-4.19.325 linux-4.19.325.tar.xz

cd ksrc
chmod +x scripts/config 2>/dev/null

echo "=== Patch Kconfig recursive dependency ==="
printf 'config HAVE_GCC_PLUGINS\n\tbool\nconfig GCC_PLUGINS\n\tbool\n\tdefault n\n' > scripts/gcc-plugins/Kconfig

python3 - <<'PY'
import re, os
for root, _, files in os.walk("."):
    if ".git" in root:
        continue
    for fn in files:
        if fn.startswith("Kconfig"):
            p = os.path.join(root, fn)
            try:
                lines = open(p, errors="ignore").readlines()
            except Exception:
                continue
            out = []
            skip = False
            changed = False
            for line in lines:
                s = line.strip()
                if re.match(r'^(menu)?config\s+\w*GCC_PLUGIN\w*', s):
                    skip = True
                    out.append("# " + line)
                    changed = True
                    continue
                if skip:
                    if s == "" or line[:1] in (" ", "\t"):
                        out.append("# " + line if s else line)
                        continue
                    skip = False
                if "GCC_PLUGIN_STRUCTLEAK" in line:
                    out.append("# " + line)
                    changed = True
                else:
                    out.append(line)
            if changed:
                open(p, "w").writelines(out)
                print("Patch:", p)
PY

echo "=== Patch injeksi Wi-Fi mac80211 (opsional) ==="
wget -q -O /tmp/wifi_inj.patch https://raw.githubusercontent.com/shouryamusic51-gif/android_kernel_samsung_a042f_nethunter-/main/add-wifi-injection-4.19.patch
if [ -s /tmp/wifi_inj.patch ]; then
  git apply /tmp/wifi_inj.patch 2>/dev/null || patch -p1 --batch --forward < /tmp/wifi_inj.patch 2>/dev/null || true
fi

echo "=== Patch driver Wi-Fi internal gen4m (opsional) ==="
wget -q -O /tmp/gen4m.patch https://raw.githubusercontent.com/Beright1976/Project-Black-Boxx/main/patches/0003-mtk-gen4m-wext-fix.patch
if [ -s /tmp/gen4m.patch ]; then
  git apply /tmp/gen4m.patch 2>/dev/null || patch -p1 --batch --forward < /tmp/gen4m.patch 2>/dev/null || true
fi

echo "=== Siapkan .config NetHunter ==="
CFG=$(find "$GITHUB_WORKSPACE" -maxdepth 4 -name "x669c-4.19.325.config" | head -n 1)
test -n "$CFG" || { echo "x669c-4.19.325.config tidak ditemukan"; exit 1; }
echo "Pakai config: $CFG"
cp "$CFG" .config

./scripts/config --file .config \
  --enable SYSVIPC \
  --enable USB_CONFIGFS \
  --enable USB_CONFIGFS_F_HID \
  --enable USB_CONFIGFS_MASS_STORAGE \
  --enable USB_CONFIGFS_RNDIS \
  --enable USB_CONFIGFS_ECM \
  --enable MAC80211 \
  --enable MAC80211_RC_MINSTREL \
  --enable CFG80211 \
  --enable CFG80211_WEXT \
  --enable ATH9K_HTC \
  --enable RT2800USB \
  --enable MT7601U \
  --enable RTL8187 \
  --enable TUN \
  --enable BPF_JIT \
  --enable OVERLAY_FS \
  --enable NAMESPACES \
  --enable USER_NS \
  --enable PID_NS \
  --enable NET_NS \
  --disable GCC_PLUGINS \
  --disable MODULE_SIG \
  --disable MODULE_SIG_ALL \
  --set-str SYSTEM_TRUSTED_KEYS "" \
  --set-str SYSTEM_REVOCATION_KEYS "" \
  --disable DEBUG_INFO \
  --disable DEBUG_INFO_BTF || true

export ARCH=arm64
export SUBARCH=arm64
export CROSS_COMPILE=aarch64-linux-gnu-
export KBUILD_BUILD_USER=github
export KBUILD_BUILD_HOST=actions

echo "=== olddefconfig ==="
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- HOSTCFLAGS="-fcommon" olddefconfig

echo "=== Compile kernel ==="
KFLAGS="-Wno-error -fcommon -Wno-array-bounds -Wno-stringop-overflow -Wno-stringop-overread -Wno-format-truncation -Wno-unused-but-set-variable -Wno-maybe-uninitialized -Wno-restrict -Wno-zero-length-bounds -Wno-format-overflow -Wno-use-after-free -Wno-address-of-packed-member"

if make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- HOSTCFLAGS="-fcommon" -j4 KCFLAGS="$KFLAGS" Image.gz; then
  echo "SUKSES Image.gz"
elif make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- HOSTCFLAGS="-fcommon" -j4 KCFLAGS="$KFLAGS" Image; then
  echo "SUKSES Image"
else
  echo "GAGAL COMPILE"
  exit 1
fi

cd "$GITHUB_WORKSPACE"

echo "=== Repack boot.img ==="
wget -q https://github.com/topjohnwu/Magisk/releases/download/v27.0/Magisk-v27.0.apk
unzip -o Magisk-v27.0.apk 'lib/x86_64/libmagiskboot.so'
mv lib/x86_64/libmagiskboot.so magiskboot
chmod +x magiskboot

./magiskboot unpack stock_boot.img

KOUT="ksrc/arch/arm64/boot"
if [ -f "$KOUT/Image" ]; then
  cp "$KOUT/Image" kernel
elif [ -f "$KOUT/Image.gz" ]; then
  gzip -dc "$KOUT/Image.gz" > kernel
else
  echo "Output kernel tidak ada"
  ls -lh "$KOUT"
  exit 1
fi

./magiskboot repack stock_boot.img new_boot.img
ls -lh new_boot.img
