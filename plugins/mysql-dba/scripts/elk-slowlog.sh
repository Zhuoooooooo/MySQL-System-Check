#!/bin/bash
# MySQL Slow Log Search via ELK Elasticsearch
#
# =====================================================
# 設定說明
# =====================================================
# 1. 在下方 case 區塊填入各環境的 ES_HOST、ES_API_KEY、SLOWLOG_INDEX
# 2. SLOWLOG_INDEX 支援 wildcard，例如：
#    - filebeat data stream：.ds-your-brand-mysql-*
#    - 固定 index 名稱：mysql-slow-log-prod
# 3. 此腳本使用自定義 pipeline 欄位格式（非 filebeat MySQL module）：
#    mysql_log_type / execute_time / mysql_source_host / sp_name / args / message
#    若你的環境使用 filebeat MySQL module，請將 health-check.md Phase 3 的欄位改回 mysql.slowlog.*
#
# Usage: elk-slowlog.sh <sitegroup> <query_json>
#
# Arguments:
#   sitegroup    環境識別碼（需與 health-check.md 環境對照表一致）
#   query_json   完整的 ES DSL query JSON

SITEGROUP=$1
QUERY_JSON=$2

# =====================================================
# 環境設定：填入各環境的 ELK 連線資訊
# =====================================================
case "$SITEGROUP" in

  env1-prd)
    ES_HOST="PLACEHOLDER_ENV1_PRD_ES_HOST"
    ES_API_KEY="PLACEHOLDER_ENV1_PRD_ES_API_KEY"
    SLOWLOG_INDEX="PLACEHOLDER_ENV1_PRD_SLOW_INDEX"
    ;;
  env1-uat)
    ES_HOST="PLACEHOLDER_ENV1_UAT_ES_HOST"
    ES_API_KEY="PLACEHOLDER_ENV1_UAT_ES_API_KEY"
    SLOWLOG_INDEX="PLACEHOLDER_ENV1_UAT_SLOW_INDEX"
    ;;
  env2-prd)
    ES_HOST="PLACEHOLDER_ENV2_PRD_ES_HOST"
    ES_API_KEY="PLACEHOLDER_ENV2_PRD_ES_API_KEY"
    SLOWLOG_INDEX="PLACEHOLDER_ENV2_PRD_SLOW_INDEX"
    ;;
  env2-uat)
    ES_HOST="PLACEHOLDER_ENV2_UAT_ES_HOST"
    ES_API_KEY="PLACEHOLDER_ENV2_UAT_ES_API_KEY"
    SLOWLOG_INDEX="PLACEHOLDER_ENV2_UAT_SLOW_INDEX"
    ;;
  *)
    echo "✗ Unknown sitegroup: $SITEGROUP" >&2
    echo "  Available: env1-uat | env1-prd | env2-uat | env2-prd" >&2
    exit 1
    ;;
esac

if [[ -z "$QUERY_JSON" ]]; then
  echo "Usage: $0 <sitegroup> '<query_json>'" >&2
  exit 1
fi

RESPONSE=$(curl -s \
  -H "Authorization: ApiKey $ES_API_KEY" \
  -H "Content-Type: application/json" \
  "$ES_HOST/$SLOWLOG_INDEX/_search" \
  -d "$QUERY_JSON")

ERROR=$(echo "$RESPONSE" | jq -r '.error.reason // ""')
if [[ -n "$ERROR" ]]; then
  echo "✗ ES Error: $ERROR" >&2
  exit 1
fi

TOTAL=$(echo "$RESPONSE" | jq '.hits.total.value')
echo "total: $TOTAL" >&2
if echo "$RESPONSE" | jq -e '.aggregations' > /dev/null 2>&1; then
  echo "$RESPONSE" | jq '.aggregations'
else
  echo "$RESPONSE" | jq '[.hits.hits[]._source]'
fi
