#!/bin/bash
# scripts/lib/gh-fetch.sh — daftar file di repo GitHub dengan tahan rate-limit.
#
# Masalah nyata di CI: panggilan API tanpa token dibatasi 60/jam per IP dan
# runner memakai IP bersama -> `curl: (22) 403`. Kalau itu terjadi build mati
# padahal yang dibutuhkan cuma daftar nama file.
#
# Urutan strategi:
#   1. API + token ($GITHUB_TOKEN / $GH_TOKEN) + header yang benar, 3x retry;
#   2. kalau gagal: unduh tarball lewat codeload.github.com (tanpa API sama sekali)
#      lalu baca daftar isinya.
#
# Pemakaian: gh_tree_listing <owner/repo> <ref> <prefix> <outfile>

gh_tree_listing() {
    local repo="$1" ref="$2" prefix="$3" out="$4"
    local tok="${GITHUB_TOKEN:-${GH_TOKEN:-}}"
    local attempt

    for attempt in 1 2 3; do
        local code
        code=$(curl -sS -o /tmp/gh-tree.json -w '%{http_code}' \
            -H "Accept: application/vnd.github+json" \
            -H "X-GitHub-Api-Version: 2022-11-28" \
            ${tok:+-H "Authorization: Bearer $tok"} \
            "https://api.github.com/repos/$repo/git/trees/$ref?recursive=1" || echo 000)
        if [ "$code" = "200" ]; then
            python3 - "$prefix" "$out" <<'PY'
import json, sys
prefix, out = sys.argv[1], sys.argv[2]
tree = json.load(open("/tmp/gh-tree.json"))["tree"]
paths = [e["path"] for e in tree
         if e["type"] == "blob" and e["path"].startswith(prefix) and e["path"].endswith(".ko")]
open(out, "w").write("\n".join(paths) + ("\n" if paths else ""))
PY
            [ -s "$out" ] && return 0
        fi
        # 403/429 = rate limit, 5xx = gangguan; tunggu lalu ulang
        echo "  [gh] API $code (percobaan $attempt/3)" >&2
        sleep $((attempt * 5))
    done

    echo "  [gh] API tidak bisa dipakai -> fallback tarball codeload" >&2
    local tgz="/tmp/gh-src.tar.gz"
    curl -fsSL --retry 3 -o "$tgz" "https://codeload.github.com/$repo/tar.gz/$ref" || return 1
    tar tzf "$tgz" | sed 's|^[^/]*/||' | grep -E "^${prefix}.*\.ko$" > "$out" || true
    [ -s "$out" ]
}

# Unduh satu file mentah: gh_raw_fetch <owner/repo> <ref> <path> <dest>
gh_raw_fetch() {
    local repo="$1" ref="$2" path="$3" dest="$4"
    curl -fsSL --retry 3 --retry-delay 3 \
        "https://raw.githubusercontent.com/$repo/$ref/$path" -o "$dest"
}
