#!/bin/sh
set -eu

image="${1:?Usage: test-nginx.sh IMAGE}"
container=$(docker run -d --rm -p 127.0.0.1::80 \
    --read-only --tmpfs /var/cache/nginx --tmpfs /var/run --tmpfs /tmp \
    --cap-drop ALL --cap-add CHOWN --cap-add SETUID --cap-add SETGID --cap-add NET_BIND_SERVICE \
    --security-opt no-new-privileges "$image")
trap 'docker stop "$container" >/dev/null' EXIT
port=$(docker port "$container" 80/tcp | head -n 1)
base="http://$port"

docker exec "$container" nginx -t
curl -sS --retry 10 --retry-all-errors --retry-delay 1 --max-time 2 -o /dev/null "$base/healthz"
docker exec "$container" wget -q --spider http://127.0.0.1/healthz

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

# check HOST PATH STATUS LOCATION [HEADER-NAME EXPECTED-VALUE]
check() {
    host=$1 path=$2 expected_status=$3 expected_location=$4
    response=$(curl -sS -D - -o /dev/null -H "Host: $host" \
        -H 'X-Forwarded-Proto: https' "$base$path" | tr -d '\r')
    status=$(printf '%s\n' "$response" | awk 'NR == 1 {print $2}')
    location=$(printf '%s\n' "$response" | awk 'tolower($1) == "location:" {print $2}')
    [ "$status" = "$expected_status" ] || fail "$host$path status=$status (want $expected_status)"
    [ "$location" = "$expected_location" ] || fail "$host$path location=$location (want $expected_location)"
    case "$location" in http://*) fail "$host$path redirects to plain http" ;; esac
    if [ $# -ge 6 ]; then
        value=$(printf '%s\n' "$response" | awk -v h="$(echo "$5" | tr 'A-Z' 'a-z'):" \
            'tolower($1) == h {sub(/^[^:]*: */, ""); print; exit}')
        [ "$value" = "$6" ] || fail "$host$path $5='$value' (want '$6')"
    fi
}

body_contains() {
    host=$1 path=$2 needle=$3
    curl -sS -H "Host: $host" "$base$path" | grep -qF "$needle" || fail "$host$path body lacks '$needle'"
}

check 127.0.0.1 /healthz 200 ''
check unknown.example / 404 ''
check www.legalfear.com '/about/?a=1&b=2' 301 'https://legalfear.com/about/?a=1&b=2'
check legalfear.com / 200 '' Cache-Control 'public, max-age=14400'
check legalfear.com /index.html 200 '' Cache-Control 'public, max-age=14400'
check legalfear.com /about/ 200 '' Cache-Control 'public, max-age=86400'
check legalfear.com /about/ 200 '' X-Xss-Protection '1; mode=block'
check legalfear.com /about 301 '/about/'
check legalfear.com /2020/08/24/preparing-for-school.html 200 '' Content-Type 'text/html'
check legalfear.com /atom.xml 200 '' Content-Type 'text/xml'
check legalfear.com /assets/css/main.css 200 '' Cache-Control 'public, max-age=86400'
check legalfear.com /feed.xml 404 ''
check legalfear.com /does-not-exist 404 ''
check legalfear.com /.git/config 403 ''
check legalfear.com /.gitattributes 403 ''
check legalfear.com /web.config 403 ''
check legalfear.com /Dockerfile 404 ''
check legalfear.com /scripts/test-nginx.sh 404 ''
body_contains legalfear.com /does-not-exist 'Page not found'
body_contains legalfear.com / 'LegalFear.com'
echo 'nginx checks passed'
