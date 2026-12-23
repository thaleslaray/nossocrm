#!/usr/bin/env bash
# =============================================================================
# Simulation test config — loaded from .env.local when available
# =============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Load .env.local if available
if [ -f "$SCRIPT_DIR/../../.env.local" ]; then
  set -a
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/../../.env.local"
  set +a
fi

# Tudo vem do ambiente (ou do .env.local). Nada de credencial ou telefone no código.
require_env() {
  local name
  for name in "$@"; do
    if [ -z "${!name:-}" ]; then
      echo "❌ Defina $name no .env.local ou no ambiente." >&2
      exit 1
    fi
  done
}

# Supabase
SUPABASE_URL="${NEXT_PUBLIC_SUPABASE_URL:-}"
SUPABASE_SERVICE_KEY="${SUPABASE_SECRET_KEY:-}"

require_env \
  SUPABASE_URL SUPABASE_SERVICE_KEY \
  EVOLUTION_CHANNEL_ID BUSINESS_PHONE \
  ZAPI_INSTANCE_ID ZAPI_TOKEN ZAPI_CLIENT_TOKEN LEAD_PHONE \
  ORG_ID

# EVOLUTION_CHANNEL_ID: id do canal Evolution em messaging_channels
# BUSINESS_PHONE: número do negócio no CRM (ex.: +5511900000000)
# ZAPI_*: instância Z-API que faz o papel do lead
# LEAD_PHONE: número do lead de teste (ex.: +5511900000001)
# ORG_ID: id da organização de teste
LEAD_PHONE_JID="${LEAD_PHONE#+}@s.whatsapp.net"
LEAD_PHONE_ENCODED="${LEAD_PHONE/+/%2B}"   # URL-encoded for Supabase REST queries

# Timings (seconds)
WEBHOOK_WAIT=${WEBHOOK_WAIT:-5}
AI_WAIT=${AI_WAIT:-20}
STATUS_WAIT=${STATUS_WAIT:-8}

# Unique run ID to isolate test data
TEST_RUN_ID="${TEST_RUN_ID:-$(date +%s)}"

# Resolve Evolution webhook secret from channel credentials at runtime
resolve_evolution_secret() {
  local secret
  secret=$(supabase_query "messaging_channels" \
    "id=eq.${EVOLUTION_CHANNEL_ID}&select=credentials" | jq -r '.[0].credentials.apiKey // empty')
  echo "$secret"
}
