#!/usr/bin/env bash
# Usage: bash <(curl -fsSL https://raw.githubusercontent.com/liyanqwq/security-tools/main/offensive/code_audit/sonar.sh) [directory]

set -Eeuo pipefail

SCANNER_IMAGE="${SCANNER_IMAGE:-sonarsource/sonar-scanner-cli}"
SONAR_CACHE="${SONAR_CACHE:-/var/sonarqube/scanner-cache}"
SONAR_HOST_URL="${SONAR_HOST_URL:-http://sonarqube:9000}"
SONAR_NETWORK="${SONAR_NETWORK:-}"

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

info() {
    printf '[*] %s\n' "$*"
}

success() {
    printf '[+] %s\n' "$*"
}

command -v docker >/dev/null 2>&1 || die "Docker is not installed or not in PATH."
docker info >/dev/null 2>&1 || die "Docker daemon is unavailable or permission is denied."

TARGET_DIR="${1:-.}"

if [[ ! -d "$TARGET_DIR" ]]; then
    die "Directory does not exist: $TARGET_DIR"
fi

TARGET_DIR="$(cd "$TARGET_DIR" && pwd -P)"
CONFIG_FILE="$TARGET_DIR/sonar-project.properties"

printf 'Target directory: %s\n' "$TARGET_DIR"

if [[ -z "${SONAR_TOKEN:-}" ]]; then
    read -r -s -p "Sonar token: " SONAR_TOKEN
    printf '\n'
fi

[[ -n "$SONAR_TOKEN" ]] || die "Sonar token cannot be empty."

if [[ ! -f "$CONFIG_FILE" ]]; then
    info "sonar-project.properties was not found."

    while true; do
        read -r -p "Project name: " PROJECT_NAME
        [[ -n "$PROJECT_NAME" ]] && break
        printf 'Project name cannot be empty.\n'
    done

    DEFAULT_PROJECT_KEY="$(
        printf '%s' "$PROJECT_NAME" |
        tr '[:upper:]' '[:lower:]' |
        sed -E 's/[^a-z0-9._:-]+/-/g; s/^-+//; s/-+$//'
    )"

    while true; do
        read -r -p "Project key [${DEFAULT_PROJECT_KEY}]: " PROJECT_KEY
        PROJECT_KEY="${PROJECT_KEY:-$DEFAULT_PROJECT_KEY}"

        if [[ "$PROJECT_KEY" =~ ^[A-Za-z0-9._:-]+$ ]] && [[ "$PROJECT_KEY" =~ [^0-9] ]]; then
            break
        fi

        printf 'Project key may contain letters, numbers, ".", "_", ":", and "-", and cannot be numbers only.\n'
    done

    cat > "$CONFIG_FILE" <<EOF
sonar.projectKey=${PROJECT_KEY}
sonar.projectName=${PROJECT_NAME}
sonar.projectVersion=1.0

sonar.sources=.
sonar.sourceEncoding=UTF-8

sonar.exclusions=**/.git/**,**/node_modules/**,**/vendor/**,**/dist/**,**/build/**,**/coverage/**,**/*.min.js
EOF

    success "Created $CONFIG_FILE"
else
    info "Using existing $CONFIG_FILE"
fi

if [[ -z "$SONAR_NETWORK" ]]; then
    SONAR_CONTAINER="$(
        docker ps \
            --filter 'name=sonarqube' \
            --format '{{.ID}}' |
        head -n 1
    )"

    if [[ -n "$SONAR_CONTAINER" ]]; then
        SONAR_NETWORK="$(
            docker inspect "$SONAR_CONTAINER" \
                --format '{{range $name, $_ := .NetworkSettings.Networks}}{{$name}}{{"\n"}}{{end}}' |
            head -n 1
        )"
    fi
fi

SONAR_NETWORK="${SONAR_NETWORK:-sonarqube_default}"

if ! docker network inspect "$SONAR_NETWORK" >/dev/null 2>&1; then
    die "Docker network '$SONAR_NETWORK' was not found. Set it manually, for example:
SONAR_NETWORK=your_network ./sonar.sh \"$TARGET_DIR\""
fi

if [[ ! -d "$SONAR_CACHE" ]]; then
    info "Creating scanner cache: $SONAR_CACHE"
    if ! mkdir -p "$SONAR_CACHE" 2>/dev/null; then
        sudo mkdir -p "$SONAR_CACHE"
    fi
fi

if [[ ! -w "$SONAR_CACHE" ]]; then
    info "Fixing scanner-cache permissions for container UID 1000."
    sudo chown -R 1000:1000 "$SONAR_CACHE"
fi

if [[ ! -w "$TARGET_DIR" ]]; then
    die "Target directory is not writable. SonarScanner needs to create .scannerwork."
fi

info "SonarQube URL: $SONAR_HOST_URL"
info "Docker network: $SONAR_NETWORK"
info "Scanner image: $SCANNER_IMAGE"
info "Starting analysis..."

docker run --rm \
    --network "$SONAR_NETWORK" \
    -e "SONAR_HOST_URL=$SONAR_HOST_URL" \
    -e "SONAR_TOKEN=$SONAR_TOKEN" \
    -v "$TARGET_DIR:/usr/src" \
    -v "$SONAR_CACHE:/opt/sonar-scanner/.sonar/cache" \
    -w /usr/src \
    "$SCANNER_IMAGE"

success "SonarQube analysis completed."
