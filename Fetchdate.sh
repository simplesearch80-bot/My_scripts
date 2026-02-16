#!/bin/bash
# ============================================================
# Script Name : flow_date_update_final.sh
# Purpose     :
#   1. Pick latest .properties file from Done folder
#   2. Read APP_NAME and AERATE_DATE
#   3. Update alim_date only for arrived flows
#   4. Keep missing flows unchanged
#   5. Legacy Hive table (STORED AS INPUTFORMAT)
# ============================================================

set -e

# ------------------------------------------------------------
# CONFIGURATION
# ------------------------------------------------------------
DONE_PATH="/hml/app/mcg_a2827/onecollection/process/oozie-hive/done"

HIVE_DB="bca"
TARGET_TABLE="bca_squad_tmp"
TEMP_TABLE="bca_squad_tmp_new"
STAGE_TABLE="stg_bca_squad"

# ------------------------------------------------------------
# STEP 1 : Validate Done path
# ------------------------------------------------------------
if ! hdfs dfs -test -d "${DONE_PATH}"; then
  echo "ERROR: Done path not found: ${DONE_PATH}"
  exit 1
fi
echo "Done path exists"

# ------------------------------------------------------------
# STEP 2 : Pick latest .properties file (by timestamp)
# ------------------------------------------------------------
LATEST_PROP_FILE=$(hdfs dfs -ls "${DONE_PATH}" \
  | grep '\.properties$' \
  | sort -k6,7 \
  | tail -1 \
  | awk '{print $8}')

if [ -z "${LATEST_PROP_FILE}" ]; then
  echo "ERROR: No .properties file found in Done folder"
  exit 1
fi
echo "Latest properties file: ${LATEST_PROP_FILE}"

# ------------------------------------------------------------
# STEP 3 : Read APP_NAME and AERATE_DATE
# ------------------------------------------------------------
APP_NAME=$(hdfs dfs -cat "${LATEST_PROP_FILE}" \
  | grep '^APP_NAME=' \
  | cut -d'=' -f2)

AERATE_DATE=$(hdfs dfs -cat "${LATEST_PROP_FILE}" \
  | grep '^AERATE_DATE=' \
  | cut -d'=' -f2)

if [ -z "${APP_NAME}" ] || [ -z "${AERATE_DATE}" ]; then
  echo "ERROR: APP_NAME or AERATE_DATE missing in properties file"
  exit 1
fi

echo "APP_NAME    : ${APP_NAME}"
echo "AERATE_DATE : ${AERATE_DATE}"

# ------------------------------------------------------------
# STEP 4 : Drop & recreate temp table (same structure)
# ------------------------------------------------------------
hive -e "
DROP TABLE IF EXISTS ${HIVE_DB}.${TEMP_TABLE};

CREATE TABLE ${HIVE_DB}.${TEMP_TABLE}
LIKE ${HIVE_DB}.${TARGET_TABLE};
"

# ------------------------------------------------------------
# STEP 5 : Rebuild data (LEFT JOIN + COALESCE)
# ------------------------------------------------------------
hive -e "
INSERT INTO TABLE ${HIVE_DB}.${TEMP_TABLE}
SELECT
    tgt.flow_id,
    COALESCE(src.alim_date, tgt.alim_date) AS alim_date
FROM ${HIVE_DB}.${TARGET_TABLE} tgt
LEFT JOIN (
    SELECT DISTINCT
           flow_id,
           '${AERATE_DATE}' AS alim_date
    FROM ${HIVE_DB}.${STAGE_TABLE}
    WHERE app_name='${APP_NAME}'
) src
ON tgt.flow_id = src.flow_id;
"

# ------------------------------------------------------------
# STEP 6 : Atomic table swap
# ------------------------------------------------------------
hive -e "
ALTER TABLE ${HIVE_DB}.${TARGET_TABLE}
RENAME TO ${TARGET_TABLE}_old;

ALTER TABLE ${HIVE_DB}.${TEMP_TABLE}
RENAME TO ${TARGET_TABLE};
"

echo "===================================================="
echo "SUCCESS:"
echo " - Arrived flows updated with new date"
echo " - Missing flows retained with old date"
echo " - No DELETE / OVERWRITE / UPDATE used"
echo "===================================================="
