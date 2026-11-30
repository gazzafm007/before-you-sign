#!/bin/bash
# Switches the Clear to Sign server to live Stripe payments.
# Run in Azure Cloud Shell:
#   curl -sL https://raw.githubusercontent.com/gazzafm007/before-you-sign/<commit>/server/_azure/stripe-live.sh | bash
# It asks for the live webhook signing secret (whsec_...). What you paste is not shown.
set -euo pipefail
RG=arpra-apps; APP=arpra-apps
LINK_URL="https://buy.stripe.com/9B69AUdWo5wCeu9fK7cMM00"
LINK_ID="plink_1UhIF0IUdOtKTmRaM8Wj4bdO"
az account set --subscription e6b741c6-705c-4169-9576-097b7dcb4f90
printf "Paste the LIVE webhook signing secret (whsec_...) and press Enter: "
read -rs WHSEC < /dev/tty; echo
case "$WHSEC" in whsec_*) ;; *) echo "That doesn't start with whsec_ - nothing changed."; exit 1;; esac
SCM=$(az webapp show -g $RG -n $APP --query "enabledHostNames[?contains(@,'.scm.')]|[0]" -o tsv)
TOKEN=$(az account get-access-token --query accessToken -o tsv)
W=$(mktemp -d); chmod 700 "$W"
curl -sf -H "Authorization: Bearer $TOKEN" "https://$SCM/api/vfs/site/private/config.php" -o "$W/config.php"
cp "$W/config.php" "$W/config.before-live.php"
WHSEC="$WHSEC" LINK_URL="$LINK_URL" LINK_ID="$LINK_ID" python3 - "$W/config.php" <<'PY'
import os, re, sys
p = sys.argv[1]; s = open(p, encoding='utf-8').read()
def setv(key, php):
    global s
    pat = re.compile(r"('%s'\s*=>\s*)(\[[^\]]*\]|'(?:[^'\\]|\\.)*'|true|false|null|[0-9]+)" % re.escape(key))
    if pat.search(s):
        s = pat.sub(lambda m: m.group(1) + php, s, count=1)
    else:
        i = s.rfind('];')
        s = s[:i] + "    '%s' => %s,\n" % (key, php) + s[i:]
setv('stripe_webhook_secret', "'" + os.environ['WHSEC'] + "'")
setv('allow_test_payments', 'false')
setv('payment_link_ids', "['" + os.environ['LINK_ID'] + "']")
setv('web_payment_link', "'" + os.environ['LINK_URL'] + "'")
open(p, 'w', encoding='utf-8').write(s)
print('settings updated')
PY
code=$(curl -s -o /dev/null -w "%{http_code}" -X PUT -H "Authorization: Bearer $TOKEN" -H "If-Match: *" \
  --data-binary @"$W/config.php" "https://$SCM/api/vfs/site/private/config.php")
echo "upload: $code"
curl -s -o /dev/null -X PUT -H "Authorization: Bearer $TOKEN" -H "If-Match: *" \
  --data-binary @"$W/config.before-live.php" "https://$SCM/api/vfs/site/private/config.before-live.php" || true
rm -rf "$W"; unset WHSEC
az webapp restart -g $RG -n $APP -o none
sleep 30
echo "App now uses: $(curl -s https://apps.arpra.org.au/bys/web-config.php | python3 -c 'import sys,json;print(json.load(sys.stdin).get("payment_link"))')"
echo "Done. (The previous settings are kept on the server as config.before-live.php.)"
