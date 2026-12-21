#!/usr/bin/env bash
# EYAD TECH - lib/cert.sh : certificate helpers shared by the SSL modules (Origin SSL, Direct SSL).

[[ -n "${EYAD_CERT_LOADED:-}" ]] && return 0
EYAD_CERT_LOADED=1

eyad_cert_names() {   # DNS names (SAN, else CN) of the first certificate in <file>
    local f="$1" out
    out="$(openssl x509 -in "$f" -noout -text 2>/dev/null | awk '/Subject Alternative Name/{getline; print}' \
           | tr ',' '\n' | sed -n 's/.*\(DNS\|IP Address\):\([^ ]*\).*/\2/p')"
    [[ -z "$out" ]] && out="$(openssl x509 -in "$f" -noout -subject -nameopt multiline 2>/dev/null | awk -F'= *' '/commonName/{print $2}')"
    printf '%s\n' "$out"
}

eyad_cert_covers() {   # eyad_cert_covers <pem> <name>   (a wildcard covers exactly one label)
    local f="$1" d="${2,,}" n
    while IFS= read -r n; do
        n="${n,,}"; [[ -n "$n" ]] || continue
        [[ "$n" == "$d" ]] && return 0
        if [[ "$n" == \*.* && "$d" == *.* && "${d#*.}" == "${n#*.}" ]]; then return 0; fi
    done < <(eyad_cert_names "$f")
    return 1
}

eyad_fp() { openssl x509 -in "$1" -noout -fingerprint -sha256 2>/dev/null; }     # of the first certificate in a file

# fingerprint of the certificate a TLS server really presents
eyad_live_fp() {   # eyad_live_fp <host> <port> <sni>
    echo | timeout 10 openssl s_client -connect "$1:$2" -servername "$3" 2>/dev/null \
        | openssl x509 -noout -fingerprint -sha256 2>/dev/null
}

# validator for a combined PEM (certificate + private key): both present, matching, not expired
eyad_pem_check() {   # eyad_pem_check <file>
    local f="$1" a b
    openssl x509 -in "$f" -noout 2>/dev/null                 || { echo "no valid certificate in the PEM"; return 1; }
    openssl x509 -in "$f" -noout -checkend 0 >/dev/null 2>&1 || { echo "the certificate is expired"; return 1; }
    openssl pkey -in "$f" -noout -passin pass: 2>/dev/null   || { echo "no valid private key in the PEM"; return 1; }
    a="$(openssl x509 -in "$f" -noout -pubkey 2>/dev/null | openssl sha256 2>/dev/null)"
    b="$(openssl pkey -in "$f" -pubout -passin pass: 2>/dev/null | openssl sha256 2>/dev/null)"
    [[ -n "$a" && "$a" == "$b" ]] || { echo "the private key does not belong to this certificate"; return 1; }
}
