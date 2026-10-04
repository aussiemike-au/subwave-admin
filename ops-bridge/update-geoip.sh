#!/bin/sh
# Downloads this month's DB-IP "IP to Country Lite" CSV into ./data.
# Free, no account, CC BY 4.0 (the app credits DB-IP). Run monthly; the
# bridge reloads the file by itself when it changes.
set -eu
cd "$(dirname "$0")"
mkdir -p data
month=$(date +%Y-%m)
url="https://download.db-ip.com/free/dbip-country-lite-${month}.csv.gz"
echo "Fetching ${url}"
curl -fsSL "$url" | gunzip > data/dbip-country-lite.csv.tmp
mv data/dbip-country-lite.csv.tmp data/dbip-country-lite.csv
echo "Saved data/dbip-country-lite.csv ($(wc -l < data/dbip-country-lite.csv) ranges)"
