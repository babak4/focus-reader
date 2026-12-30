#!/bin/bash
# Installs the Kokoro model and English voices for Focus Reader, or removes them with --uninstall.
set -euo pipefail

folder="${KOKORO_DIR:-$HOME/Library/Application Support/FocusReader/Kokoro}"
hub="https://huggingface.co"
# Fixed commits, so that the files are always the ones the checksums below are for. The app accepts no
# other model.
model_url="$hub/mlx-community/Kokoro-82M-bf16/resolve/a71e4d38b236d968966a2002c4c895dbd12b1c3c"
voices_url="$hub/mweinbach/Kokoro-82M-Swift/resolve/98623f832fc74ac3e2eaf2074171af7ac364b183/MLX_GPU/voices"

model="kokoro-v1_0.safetensors"
model_size=327115152
model_sum="4e9ecdf03b8b6cf906070390237feda473dc13327cb8d56a43deaa374c02acd8"
voice_size=522368
# Each voice and its SHA-256.
voices="
af_bella adf92f9d074ce202966ac1aecd25c5f0eb9e8395d8d3ccb519f77ab321c98952
af_heart 0212418aafafb1e9878f3300787937aa401ac937cff8c0310ffa32963d96c77b
af_nicole d0c96b799c867a9c03a210f5385353097b0f6ef12f7ab3d777d3227853b129c4
af_sarah 04c3eff66b437ea6a91f9d8ab170660c67057834553b8a2177bc6ec025ce6025
af_sky f0ad8d667e3083ace595b46430a99b2204b33d52175558eb057519ae416f2d18
am_adam 836a3c058f9397161580bd8c1925fba35c826e8da718da4b82b9fcdeec8ae5a1
am_michael bbb62b3eae08e060f2fcf972d5434144add02bc5f2cc592403f90cab40ae1f4f
bf_emma 806fe5ac92bfd3b393d063e935b0af4b5f45e08c638765725bb60f8097f0f910
bf_isabella c8fb97c6bb59c159e6bdb3f10df100b0b14cf34205ef478882f6afa554d51caf
bm_george 7692b2123ac5c99ffdcb5dfe8ea6e8f3bad7f2ae040ae3bddfc443241b5c5c21
bm_lewis 1d8385549ec987e3e353f639393f6fc18d288c1cd644d49b6bc5990ecfeef6f0
"

fail() {
    echo "$1" >&2
    exit 1
}

# With a slash at the end, a link to a folder is not seen to be a link.
while [[ "$folder" == ?*/ ]]; do folder="${folder%/}"; done

# The list of files to fetch is split at tabs and line ends.
case "$folder" in
    /) fail "KOKORO_DIR must not be /" ;;
    *$'\t'* | *$'\n'*) fail "KOKORO_DIR must not contain tabs or line ends." ;;
    /*) ;;
    *) fail "KOKORO_DIR must be an absolute path, not $folder" ;;
esac

# Whether the file is there and whole.
matches() {
    [ -f "$1" ] && [ "$(shasum -a 256 < "$1" | cut -d ' ' -f 1)" = "$2" ]
}

# A folder in a file's place would take the download inside it.
check_target() {
    if [ -e "$1" ] && [ ! -f "$1" ]; then
        fail "$1 is in the way: it is not a file. Move it elsewhere and run this again."
    fi
}

uninstall() {
    if [ ! -d "$folder" ]; then
        echo "Nothing to remove: there is no $folder"
        return
    fi
    # Only what the install puts there. A reader's own voices stay.
    rm -f "$folder/$model" "$folder/$model.part"
    while read -r key sum; do
        [ -n "$key" ] || continue
        rm -f "$folder/voices/$key.npy" "$folder/voices/$key.npy.part"
    done <<< "$voices"
    for dir in "$folder/voices" "$folder"; do
        [ -d "$dir" ] || continue
        # A link is the reader's own, and so is what it leads to.
        [ ! -L "$dir" ] || continue
        # Finder's own file would keep an otherwise empty folder.
        if [ "$(ls -A "$dir")" = ".DS_Store" ]; then rm "$dir/.DS_Store"; fi
        rmdir "$dir" 2> /dev/null || true
    done
    if [ ! -e "$folder" ]; then
        echo "Removed Kokoro's model and voices, and $folder"
        return
    fi
    echo "Removed Kokoro's model and voices."
    local kept
    # -L looks through links, so that what is behind them is named.
    kept=$(find -L "$folder" ! -type d ! -name .DS_Store) || true
    if [ -n "$kept" ]; then
        echo "Kept these, which this script did not install:"
        echo "$kept"
    fi
    for dir in "$folder" "$folder/voices"; do
        if [ -L "$dir" ]; then echo "Left the link $dir, which this script did not make."; fi
    done
}

# Downloads to a name the app does not look at, and moves it into place only once it has been checked,
# so that the app never sees half a file.
fetch() {
    local url="$1" file="$2" sum="$3"
    part="$file.part"
    rm -f "$part"
    # -q comes first: no settings from ~/.curlrc, so that nothing of the reader's goes with the request.
    curl -q --fail --location --proto '=https' --proto-redir '=https' --retry 2 --connect-timeout 20 \
        --speed-limit 1000 --speed-time 60 --progress-bar --output "$part" "$url" \
        || fail "The download failed. Check the connection and run this again."
    matches "$part" "$sum" || fail "${file##*/} did not arrive whole (wrong checksum). Run this again."
    mv -f "$part" "$file"
}

install() {
    mkdir -p "$folder/voices" || fail "Could not make $folder"

    # "url file sum" of each file that is missing or damaged, split by tabs as the folder has spaces.
    local wanted="" count=0 bytes=0
    while read -r key sum; do
        [ -n "$key" ] || continue
        check_target "$folder/voices/$key.npy"
        matches "$folder/voices/$key.npy" "$sum" && continue
        wanted+="$voices_url/$key.npy"$'\t'"$folder/voices/$key.npy"$'\t'"$sum"$'\n'
        count=$((count + 1))
        bytes=$((bytes + voice_size))
    done <<< "$voices"
    # The model goes last, as the app offers the voices once it is there.
    check_target "$folder/$model"
    if ! matches "$folder/$model" "$model_sum"; then
        wanted+="$model_url/$model"$'\t'"$folder/$model"$'\t'"$model_sum"$'\n'
        count=$((count + 1))
        bytes=$((bytes + model_size))
    fi

    if [ "$count" -eq 0 ]; then
        echo "Kokoro is already installed in $folder"
        return
    fi

    local megabytes=$(((bytes + 999999) / 1000000)) free
    free=$(df -Pk "$folder" | awk 'NR == 2 { print $4 }')
    # With some to spare, so that the disk is not filled to the last byte.
    [ $((free * 1024)) -ge $((bytes + 100000000)) ] \
        || fail "Not enough free disk space: $megabytes MB is needed, and 100 MB to spare."
    echo "Downloading $count file(s), $megabytes MB, from huggingface.co into $folder"

    local url file sum number=0
    trap 'rm -f "${part:-}"' EXIT
    trap 'exit 130' INT TERM
    while IFS=$'\t' read -r url file sum; do
        [ -n "$url" ] || continue
        number=$((number + 1))
        echo "[$number/$count] ${file##*/}"
        fetch "$url" "$file" "$sum"
    done <<< "$wanted"
    echo "Done. In Focus Reader, open Aa and pick a (Kokoro) voice under Voice."
}

case "$#:${1:-}" in
    0:) install ;;
    1:--uninstall) uninstall ;;
    *)
        echo "Usage: $0 [--uninstall]" >&2
        exit 2
        ;;
esac
