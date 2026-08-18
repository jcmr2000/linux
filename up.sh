#!/usr/bin/env bash
#
# github_upload_test.sh
#
# Prueba aislada de autenticación y subida a GitHub mediante REST API.
# NO ejecuta el diagnóstico del servidor.
#
# IMPORTANTE:
# 1) Reemplazar GITHUB_TOKEN en el servidor.
# 2) No subir este script a un repositorio público después de poner el token real.
#

set -u
export LC_ALL=C

# ==============================================================================
# CONFIGURACION
# ==============================================================================
GITHUB_OWNER="jcmr2000"
GITHUB_REPO="linux"
GITHUB_BRANCH="main"
GITHUB_DEST_DIR="diagnostics"

# REEMPLAZAR EN EL SERVIDOR:
GITHUB_TOKEN="REEMPLAZAR_CON_GITHUB_PAT"

API_VERSION="2026-03-10"
API_BASE="https://api.github.com"

HOST="$(hostname -s 2>/dev/null || hostname)"
TS="$(date +%Y%m%d_%H%M%S)"
TEST_FILE="/tmp/github_upload_test_${HOST}_${TS}.txt"
RESPONSE_FILE="/tmp/github_api_response_${TS}.json"

cleanup() {
    rm -f "$RESPONSE_FILE" 2>/dev/null || true
}
trap cleanup EXIT

section() {
    echo
    echo "================================================================================"
    echo "$1"
    echo "================================================================================"
}

api_call() {
    # Uso:
    # api_call METHOD URL [DATA_FILE]
    local method="$1"
    local url="$2"
    local data_file="${3:-}"

    if [ -n "$data_file" ]; then
        curl -sS \
            -o "$RESPONSE_FILE" \
            -w "%{http_code}" \
            -X "$method" \
            -H "Accept: application/vnd.github+json" \
            -H "Authorization: Bearer ${GITHUB_TOKEN}" \
            -H "X-GitHub-Api-Version: ${API_VERSION}" \
            "$url" \
            --data-binary @"$data_file"
    else
        curl -sS \
            -o "$RESPONSE_FILE" \
            -w "%{http_code}" \
            -X "$method" \
            -H "Accept: application/vnd.github+json" \
            -H "Authorization: Bearer ${GITHUB_TOKEN}" \
            -H "X-GitHub-Api-Version: ${API_VERSION}" \
            "$url"
    fi
}

show_api_error() {
    if command -v python3 >/dev/null 2>&1; then
        python3 - "$RESPONSE_FILE" <<'PY'
import json, sys
p=sys.argv[1]
try:
    data=json.load(open(p))
    for key in ("message","status","documentation_url"):
        if key in data:
            print(f"{key}: {data[key]}")
except Exception:
    print(open(p, errors="replace").read())
PY
    else
        cat "$RESPONSE_FILE"
    fi
}

section "1. DEPENDENCIAS"

for BIN in curl base64; do
    if ! command -v "$BIN" >/dev/null 2>&1; then
        echo "ERROR: falta el comando '$BIN'."
        exit 1
    fi
done

echo "OK: curl disponible."
echo "OK: base64 disponible."

section "2. VALIDACION LOCAL DEL TOKEN"

if [ -z "${GITHUB_TOKEN}" ] || [ "${GITHUB_TOKEN}" = "REEMPLAZAR_CON_GITHUB_PAT" ]; then
    echo "ERROR: GITHUB_TOKEN no fue configurado."
    echo
    echo 'Editar esta linea:'
    echo 'GITHUB_TOKEN="REEMPLAZAR_CON_GITHUB_PAT"'
    exit 2
fi

# No mostramos el token. Solo chequeos de formato.
TOKEN_LENGTH=${#GITHUB_TOKEN}

echo "Longitud del token: ${TOKEN_LENGTH} caracteres"

if printf '%s' "$GITHUB_TOKEN" | grep -q '[[:space:]]'; then
    echo "ERROR: el token contiene espacios, TAB o saltos de linea."
    echo "Revise cómo fue pegado dentro de GITHUB_TOKEN."
    exit 3
fi

case "$GITHUB_TOKEN" in
    github_pat_*|ghp_*)
        echo "Formato/prefijo: compatible con PAT de GitHub."
        ;;
    *)
        echo "ADVERTENCIA: prefijo del token no reconocido como PAT habitual."
        ;;
esac

section "3. CONECTIVIDAD CON GITHUB"

echo "+ curl -I https://api.github.com"
if ! curl -sS --connect-timeout 10 --max-time 20 -I "$API_BASE" >/dev/null; then
    echo "ERROR: no se puede conectar con api.github.com."
    echo "Revisar DNS, proxy, firewall o salida HTTPS."
    exit 4
fi

echo "OK: api.github.com accesible."

section "4. PRUEBA DE AUTENTICACION"

HTTP_CODE="$(api_call GET "${API_BASE}/user")"

echo "HTTP Status: $HTTP_CODE"

case "$HTTP_CODE" in
    200)
        echo "OK: el token es válido y GitHub lo autenticó."
        if command -v python3 >/dev/null 2>&1; then
            python3 - "$RESPONSE_FILE" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print("Usuario autenticado:", d.get("login","<desconocido>"))
PY
        else
            grep -o '"login":[^,]*' "$RESPONSE_FILE" | head -1 || true
        fi
        ;;
    401)
        echo "ERROR 401: GitHub rechazó el token como credencial."
        show_api_error
        echo
        echo "Revisar:"
        echo " - que el PAT no esté vencido o revocado"
        echo " - que se haya copiado completo"
        echo " - que no tenga espacios/saltos de línea"
        echo " - que se esté usando un PAT nuevo y válido"
        exit 10
        ;;
    *)
        echo "ERROR: autenticación respondió HTTP $HTTP_CODE."
        show_api_error
        exit 11
        ;;
esac

section "5. PRUEBA DE ACCESO AL REPOSITORIO"

HTTP_CODE="$(api_call GET "${API_BASE}/repos/${GITHUB_OWNER}/${GITHUB_REPO}")"

echo "Repositorio: ${GITHUB_OWNER}/${GITHUB_REPO}"
echo "HTTP Status: $HTTP_CODE"

case "$HTTP_CODE" in
    200)
        echo "OK: el token puede acceder al repositorio."
        ;;
    403)
        echo "ERROR 403: autenticado, pero acceso rechazado."
        show_api_error
        exit 20
        ;;
    404)
        echo "ERROR 404: repositorio no visible para el token o nombre incorrecto."
        echo "Con fine-grained PAT, confirmar que el repo '${GITHUB_REPO}' fue seleccionado."
        show_api_error
        exit 21
        ;;
    *)
        echo "ERROR: acceso al repositorio respondió HTTP $HTTP_CODE."
        show_api_error
        exit 22
        ;;
esac

section "6. CREAR ARCHIVO DE PRUEBA LOCAL"

cat > "$TEST_FILE" <<EOF
GitHub upload test
==================
Host: ${HOST}
Fecha: $(date)
Repositorio: ${GITHUB_OWNER}/${GITHUB_REPO}
Branch: ${GITHUB_BRANCH}

Este archivo fue creado exclusivamente para validar la subida vía GitHub REST API.
No contiene información de diagnóstico.
EOF

echo "Archivo local:"
echo "$TEST_FILE"
echo
cat "$TEST_FILE"

section "7. PREPARAR SUBIDA"

DEST="${GITHUB_DEST_DIR}/$(basename "$TEST_FILE")"
API_URL="${API_BASE}/repos/${GITHUB_OWNER}/${GITHUB_REPO}/contents/${DEST}"
PAYLOAD="$(mktemp /tmp/github_payload.XXXXXX.json)"

if base64 --help 2>&1 | grep -q -- '-w'; then
    CONTENT="$(base64 -w 0 "$TEST_FILE")"
else
    CONTENT="$(base64 "$TEST_FILE" | tr -d '\n')"
fi

# Generar JSON con Python si existe, para evitar problemas de escape.
if command -v python3 >/dev/null 2>&1; then
    python3 - "$CONTENT" "$GITHUB_BRANCH" "$(basename "$TEST_FILE")" "$PAYLOAD" <<'PY'
import json,sys
content,branch,name,path=sys.argv[1:]
payload={
    "message": f"Test GitHub API upload: {name}",
    "content": content,
    "branch": branch
}
with open(path,"w") as f:
    json.dump(payload,f)
PY
else
    printf '{"message":"GitHub API upload test","content":"%s","branch":"%s"}' \
        "$CONTENT" "$GITHUB_BRANCH" > "$PAYLOAD"
fi

echo "Destino GitHub:"
echo "${GITHUB_OWNER}/${GITHUB_REPO}/${DEST}"

section "8. PRUEBA DE SUBIDA"

HTTP_CODE="$(api_call PUT "$API_URL" "$PAYLOAD")"

echo "HTTP Status: $HTTP_CODE"

case "$HTTP_CODE" in
    200|201)
        echo "OK: SUBIDA EXITOSA."
        echo
        echo "Archivo creado en:"
        echo "https://github.com/${GITHUB_OWNER}/${GITHUB_REPO}/blob/${GITHUB_BRANCH}/${DEST}"
        ;;
    401)
        echo "ERROR 401: GitHub dejó de aceptar la credencial."
        show_api_error
        exit 30
        ;;
    403)
        echo "ERROR 403: el token está autenticado pero no tiene permiso para escribir."
        echo
        echo "Para un fine-grained PAT, verificar:"
        echo "Repository access : ${GITHUB_REPO}"
        echo "Repository permissions -> Contents : Read and write"
        show_api_error
        exit 31
        ;;
    404)
        echo "ERROR 404: repo/rama no accesible para el token."
        show_api_error
        exit 32
        ;;
    409)
        echo "ERROR 409: conflicto al crear el commit."
        show_api_error
        exit 33
        ;;
    422)
        echo "ERROR 422: GitHub rechazó los datos de la operación."
        show_api_error
        exit 34
        ;;
    *)
        echo "ERROR: GitHub respondió HTTP $HTTP_CODE."
        show_api_error
        exit 35
        ;;
esac

rm -f "$PAYLOAD"
unset CONTENT

section "9. RESULTADO"

echo "Todas las pruebas principales finalizaron correctamente:"
echo "  [OK] Conectividad"
echo "  [OK] Autenticación"
echo "  [OK] Acceso al repositorio"
echo "  [OK] Permiso de escritura / subida"
echo
echo "Archivo de prueba local conservado:"
echo "$TEST_FILE"
