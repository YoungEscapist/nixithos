#!/usr/bin/env bash
# Executed only in the networkless VM. Each group gets its own scratch directory.
set -euo pipefail
test "$(id -un)" = fixture
test -f /etc/tool-tests.sh
trap 'echo "Failed $1 test at line $LINENO" >&2' ERR
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
mkdir sample
printf '%s\n' '{"level":"info","message":"nixith-demo-event"}' > sample/event.json
src=sample/event.json

# Give the TUI programs a pseudoterminal and exit with their own quit key.
terminal_test() {
    (sleep 1; printf q) | TERM=xterm-256color timeout 12 \
        script -qec "stty rows 30 cols 98; $1" /dev/null > screen
    grep -aFq "$2" screen
}

case $1 in
    access)
        getfacl "$src" | grep -F 'user::rw-'
        setfattr -n user.test -v demo "$src"
        test "$(getfattr --only-values -n user.test "$src")" = demo
        getcap -v "$src" | grep -F "$src"
        reader=$(readlink -f "$(command -v grep)")
        bwrap --ro-bind /nix/store /nix/store --ro-bind "$work/sample" /data \
            "$reader" -F nixith-demo-event /data/event.json
        echo '{"role":"reviewer"}' | opa eval -I -f raw 'input.role == "reviewer"' | grep -Fx true
        ;;
    archives)
        zip -q sample.zip "$src"
        unzip -p sample.zip "$src" | cmp - "$src"
        7zz t sample.zip
        bsdtar -tf sample.zip | grep -Fx "$src"
        echo "$src" | cpio -o > sample.cpio
        cpio -it < sample.cpio | grep -Fx "$src"
        for codec in brotli lz4 zstd; do
            "$codec" -c "$src" | "$codec" -dc | cmp - "$src"
        done
        ;;
    backup)
        rsync -a sample/ copy/
        rdiff-backup --api-version 201 backup sample delta
        cmp "$src" copy/event.json
        cmp "$src" delta/event.json
        par2 create -q -q -n1 -b4 demo.par2 "$src"
        par2 verify -q -q demo.par2
        borg init --encryption=none borg-test
        borg create borg-test::example "$src"
        borg extract --stdout borg-test::example "$src" | cmp - "$src"
        export RESTIC_REPOSITORY="$work/restic-test" RESTIC_PASSWORD=fixture-only
        restic init -q
        restic backup -q "$src"
        restic dump latest "/$src" | cmp - "$src"
        age-keygen -o disposable 2>/dev/null
        age -r "$(age-keygen -y disposable)" "$src" | age -d -i disposable | cmp - "$src"
        ;;
    data)
        jq -e '.level == "info"' "$src"
        gron "$src" | grep -F 'json.level = "info"'
        echo 'message: demo' | yq '.message' | grep -Fx demo
        echo '<event>demo</event>' | xmlstarlet sel -t -v '/event' | grep -Fx demo
        printf 'n\n3\n5\n' > counts.csv
        jc --csv < counts.csv | jq -e 'length == 2'
        mlr --csv stats1 -a sum -f n counts.csv | grep -Fx 8
        sqlite3 :memory: "select json_extract(readfile('$src'), '$.level')" | grep -Fx info
        duckdb -csv -noheader :memory: "select sum(n) from 'counts.csv'" | grep -Fx 8
        ;;
    detection)
        # Match a harmless marker in one file. No external signatures or samples.
        echo 'rule Demo { condition: false }' > empty.yar
        echo 'rule Example { strings: $demo = "nixith-demo-event" condition: $demo }' > sample.yar
        yara sample.yar "$src" | grep -F "Example $src"
        test -z "$(yara empty.yar "$src")"
        marker=$(printf nixith-demo-event | od -An -v -tx1 | tr -d ' \n')
        printf 'Nixith.Example:0:*:%s\n' "$marker" > sample.ndb
        echo 'ordinary file' > other.txt
        clamscan --no-summary -d sample.ndb other.txt
        result=0
        clamscan --no-summary -d sample.ndb "$src" > report || result=$?
        test "$result" = 1
        grep -F 'Nixith.Example' report
        printf 'database_in=file:%s/baseline\ndatabase_out=file:%s/baseline\n%s/sample p+s+sha256\n' \
            "$work" "$work" "$work" > aide.conf
        aide -c "$work/aide.conf" --init
        aide -c "$work/aide.conf" --check
        echo 'type=SERVICE_START msg=audit(1700000000.001:1): unit=demo-service res=success' > audit.log
        ausearch -if "$work/audit.log" -m SERVICE_START --raw | grep -F demo-service
        for watcher in 'inotifywait -q -e create' 'fswatch -1'; do
            timeout 8 $watcher sample > watcher.log &
            pid=$!
            for i in $(seq 1 50); do
                touch "sample/item-$i"
                if ! kill -0 "$pid" 2>/dev/null; then break; fi
                sleep 0.1
            done
            wait "$pid"
            grep -F sample watcher.log
        done
        ;;
    files)
        fd -t f '^event[.]json$' sample | grep -Fx "$src"
        file -b --mime-type "$src" | grep -Fx application/json
        cp /etc/tool-fixtures/pixel.jpg pixel.jpg
        jpeginfo -c pixel.jpg | grep -F OK
        exiftool -overwrite_original -Artist=Example pixel.jpg
        exiv2 -p s pixel.jpg | grep -F '1 x 1'
        exiftool -s3 -ImageWidth pixel.jpg | grep -Fx 1
        mediainfo --Inform='Image;%Width%' pixel.jpg | grep -Fx 1
        echo 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=' | base64 -d > pixel.png
        pngcheck pixel.png
        # A blank, one-page PDF with an attached synthetic log.
        printf '%s\n' '%PDF-1.4' '1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj' \
            '2 0 obj << /Type /Pages /Count 1 /Kids [3 0 R] >> endobj' \
            '3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 32 32] >> endobj' \
            'xref' '0 4' '0000000000 65535 f ' '0000000009 00000 n ' \
            '0000000058 00000 n ' '0000000115 00000 n ' \
            'trailer << /Size 4 /Root 1 0 R >>' 'startxref' 184 '%%EOF' > blank.pdf
        qpdf blank.pdf --add-attachment "$src" -- demo.pdf
        qpdf --list-attachments demo.pdf | grep -F event.json
        pdfinfo demo.pdf | grep -E '^Pages: +1$'
        ;;
    integrity)
        b3sum "$src" | b3sum -c -
        hashdeep -c sha256 "$src" | grep -F event.json
        rhash --sha256 "$src" | grep -F event.json
        fsverity digest "$src" | grep -F sha256
        echo '{"level":"warning"}' > changed.json
        difft --color never "$src" changed.json | grep -F warning
        minisign -G -W -p disposable.pub -s disposable.key
        minisign -S -s disposable.key -m "$src"
        minisign -V -p disposable.pub -m "$src"
        ;;
    logs)
        bat --plain --paging=never "$src" | rg -F nixith-demo-event
        lnav -n "$src" | grep -F nixith-demo-event
        tspin --print "$src" | grep -F nixith-demo-event
        agrind '* | json | count by level' < "$src" | grep -F info
        echo '192.0.2.1 - - [01/Jan/2020:00:00:00 +0000] "GET /example HTTP/1.1" 200 12 "-" "Fixture"' > access.log
        goaccess --no-global-config --log-format=COMBINED --no-term-resolver access.log -o report.json
        jq -e '.general.valid_requests == 1' report.json
        terminal_test "multitail -n 1 $src" nixith-demo-event
        ;;
    packages)
        export SYFT_CHECK_FOR_APP_UPDATE=false
        echo 'nixith-example==1.0.0' > sample/requirements.txt
        syft scan -q dir:sample -o syft-json > sbom.json
        jq -e '.artifacts | any(.name == "nixith-example" and .version == "1.0.0")' sbom.json
        reuse --root sample spdx > sample.spdx
        grep -F 'SPDXVersion:' sample.spdx
        # Generate a disposable test pair and derive the same public half offline.
        export COSIGN_PASSWORD=disposable-example-only
        cosign generate-key-pair --output-key-prefix example </dev/null >/dev/null
        cosign public-key --key example.key | cmp - example.pub

        # All Nix writes must stay in the guest's temporary overlay.
        findmnt -rn -o FSTYPE -T /nix/store | grep -Fx overlay
        export NIX_CONFIG='experimental-features = nix-command flakes
        substituters ='
        echo v1 > demo-1.0
        echo v2 > demo-2.0
        old=$(nix-store --add demo-1.0)
        new=$(nix-store --add demo-2.0)
        nvd --color never diff "$old" "$new" | grep -F '1.0 -> 2.0'
        nix-tree --dot "$new" | grep -F digraph
        for version in old new; do
            nix-instantiate -E "derivation { name = \"fixture\"; builder = \"/bin/false\";
                system = builtins.currentSystem; demo = \"$version\"; }" > "$version.drv"
        done
        nix-diff --color never "$(cat old.drv)" "$(cat new.drv)" | grep -F 'demo='
        ;;
    recovery)
        # Only regular files in this directory. No mounts or block devices.
        truncate -s 1440K floppy.img
        mformat -i floppy.img ::
        mcopy -i floppy.img "$src" ::event.json
        mdir -i floppy.img :: | grep -i event
        ddrescue -q floppy.img duplicate.img map
        cmp floppy.img duplicate.img
        testdisk /list duplicate.img | grep -F duplicate.img
        truncate -s 8M ext.img
        mke2fs -q -t ext2 -d sample ext.img
        e2ls ext.img:/ | grep -F event.json
        mksquashfs sample sample.sqfs -quiet -noappend -processors 1
        unsquashfs -cat sample.sqfs event.json | cmp - "$src"
        mkfs.erofs sample.erofs sample
        dump.erofs --path=/event.json sample.erofs | grep -F event.json
        ;;
    system)
        terminal_test "htop -p $$" PID
        procs --no-header "$$" | grep -F "$$"
        pstree -p "$$" | grep -F "($$)"
        lsof -a -p "$$" -d cwd -Fn | grep -F "$work"
        pidstat -p "$$" | grep -F "$$"
        smemstat -p "$$" | grep -F "$$"
        ncdu -o- sample | grep -F event.json
        duf -json | jq -e 'length > 0'
        ;;
    *) exit 2 ;;
esac
