#!/usr/bin/env bash

# ---------------------------------------------
# 🔐 Mount & 🔗 BindFS Script
# Maps are defined below to support hostname-based mounting and flexible bindfs links.
# Each entry uses '|' as a delimiter for easy parsing.
# ---------------------------------------------

# Prompt for LUKS password
sudo echo
read -p "Pass encrypt: " encrypt_Pass
echo "$encrypt_Pass"

# ---------------------------------------------
# 🚀 Drive Map
# Format: "hostname|uuid|mapper_name|mount_path|encrypt|mount"
# 'encrypt': yes = LUKS, no = plain UUID
# 'mount': yes = mount it, no = just unlock (or ignore if not encrypted)
# ---------------------------------------------
DRIVES=(
  "khangpc|e79ab19a-b0d0-481c-b702-d95e876b98a3|SG_Skyhawk_AI_8TB|/TA_Data/01_Operating|yes|yes"
  #"tiny|eee170a3-d197-4bb5-b3df-8f99d60fc647|Transcend_SSD_1TB|/mnt/raid20250731|yes|yes"
  "all|e9e6ee2d-40b6-4def-92ca-ee186e81decf|||no|yes"

  # RAID1 setup — unlock both, mount only one
  "tiny|6754eb14-d778-4018-a1a9-21970dc1c7a4|WDCWD62PURZ-85B3AY0_WD-C800LBLG_5.5T_20250731|/TA_Data/01_Operating|yes|yes"
  "tiny|baeb99e6-b2ce-45da-8b04-cd300a1a0589|ST6000VX001-2BD186_ZR10G3KX_5.5T_20250731|/TA_Data/01_Operating|yes|no"
)

# ---------------------------------------------
# 🔗 BindFS Map
# Format: "source_path|target_path|group"
# Supports flexible folder linking with permission mirroring.
# ---------------------------------------------
BINDFS_MAP=(
  "/TA_Data/01_Operating/NoBK/01_Family/|/TA_Data/03_Link/For_Family/NoBK_01_Family|@TA_Data_Family"
  "/TA_Data/01_Operating/BK/01_Family/|/TA_Data/03_Link/For_Family/BK_01_Family|@TA_Data_Family"
  # "/TA_Data/01_Operating/NoBK/38_NoSync/For_Family/|/TA_Data/03_Link/For_Family/NoBK_38_NoSync/For_Family|@TA_Data_Family"
)

# ---------------------------------------------
# 🧩 Mount Logic
# ---------------------------------------------
CURRENT_HOST=$(hostname)
sleep .5

MOUNTED_PATHS=()

echo " ── 🔓 First Pass: Decrypt all encrypted devices"
declare -A UUID_MAPPER_MAP=()

for drive in "${DRIVES[@]}"; do
  IFS='|' read -r host uuid mapper path encrypted mount_flag <<< "$drive"

  if [[ "$host" == "$CURRENT_HOST" || "$host" == "all" ]]; then
    if [[ "$encrypted" == "yes" ]]; then
      # Try to find existing mapper by UUID
      existing_mapper=$(lsblk -ndo NAME,UUID | awk -v u="$uuid" '$2==u {print $1}')
      if [[ -n "$existing_mapper" && -e "/dev/mapper/$existing_mapper" ]]; then
        echo "🔓 UUID $uuid already mapped as '$existing_mapper'. Skipping decryption."
        UUID_MAPPER_MAP["$uuid"]="$existing_mapper"
      elif [[ -e "/dev/mapper/$mapper" ]]; then
        echo "🔓 Mapper '$mapper' already exists at /dev/mapper/$mapper. Skipping decryption."
        UUID_MAPPER_MAP["$uuid"]="$mapper"
      else
        echo "🔐 Unlocking LUKS device with UUID $uuid → mapper name '$mapper'..."
        if echo -n "$encrypt_Pass" | sudo cryptsetup open --type luks /dev/disk/by-uuid/$uuid "$mapper" -d -; then
          UUID_MAPPER_MAP["$uuid"]="$mapper"
        else
          echo "❌ Failed to unlock UUID $uuid — already mapped or error occurred."
          # Try to detect the actual mapper name again
          fallback_mapper=$(lsblk -ndo NAME,UUID | awk -v u="$uuid" '$2==u {print $1}')
          if [[ -n "$fallback_mapper" ]]; then
            echo "🔍 Found fallback mapper '$fallback_mapper' for UUID $uuid."
            UUID_MAPPER_MAP["$uuid"]="$fallback_mapper"
          fi
        fi
      fi
    fi
  fi
done



echo " ── 🗂️ Second Pass: Mount all devices"
for drive in "${DRIVES[@]}"; do
  IFS='|' read -r host uuid mapper path encrypted mount_flag <<< "$drive"

  if [[ "$host" == "$CURRENT_HOST" || "$host" == "all" ]]; then
    if [[ "$mount_flag" == "yes" && -n "$path" ]]; then
      if mountpoint -q "$path"; then
        echo "📌 Mount point $path already mounted, skipping."
      else
        if [[ ! -d "$path" ]]; then
          echo "📁 Mount point $path does not exist. Creating..."
          mkdir -p "$path"
        fi

        if [[ "$encrypted" == "yes" ]]; then
          actual_mapper="${UUID_MAPPER_MAP[$uuid]:-$mapper}"
          echo "🗂️ Mounting /dev/mapper/$actual_mapper to $path with zstd compression..."
          sudo mount -o compress=zstd:8 /dev/mapper/"$actual_mapper" "$path"
        else
          echo "🗂️ Mounting UUID=$uuid to $path..."
          sudo mount UUID="$uuid" "$path"
        fi
      fi
      MOUNTED_PATHS+=("$path")
    fi
  fi
done



# ---------------------------------------------
# 🔗 BindFS Logic
# ---------------------------------------------

for bind in "${BINDFS_MAP[@]}"; do
  IFS='|' read -r src tgt group <<< "$bind"
  
  if [[ -d "$tgt" && $(ls -A "$tgt") ]]; then
    echo "⚠️  BindFS target directory '$tgt' is not empty. Skipping bindfs mount to avoid crash."
    continue
  fi
  
  bindfs "$src" "$tgt" --perms=0770 --mirror-only="$group" --chown-ignore --chgrp-ignore
done


# ---------------------------------------------
# 📝 Summary of ready mounts
# ---------------------------------------------

echo
echo "🚩 Mounted and ready filesystems:"

# Collect all mount paths from DRIVES (only those with non-empty mount_path)
ALL_MOUNT_PATHS=()
for drive in "${DRIVES[@]}"; do
  IFS='|' read -r _ _ _ path _ _ <<< "$drive"
  if [[ -n "$path" ]]; then
    ALL_MOUNT_PATHS+=("$path")
  fi
done

# Remove duplicates by using associative array (bash 4+)
declare -A unique_paths=()
for p in "${ALL_MOUNT_PATHS[@]}"; do
  unique_paths["$p"]=1
done

# Check which unique paths are mounted and print once
for path in "${!unique_paths[@]}"; do
  if mountpoint -q "$path"; then
    echo "  ✔ $path"
  fi
done
echo