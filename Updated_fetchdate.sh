#!/bin/bash
# ============================================================
# Script Name : flow_date_update_final.sh
# Purpose     :
#   1. Pick .properties file from RUNNING folder
#   2. Read APP_NAME and AERATE_DATE
#   3. Update alim_date only for arrived flows
#   4. Keep missing flows unchanged
# ============================================================

set -e

# ------------------------------------------------------------
# CONFIGURATION
# ------------------------------------------------------------
RUNNING_PATH="/hml/app/mcg_a2827/onecollection/process/oozie-hive/running"

HIVE_DB="bca"
TARGET_TABLE="bca_squad_tmp"
TEMP_TABLE="bca_squad_tmp_new"
STAGE_TABLE="stg_bca_squad"

# ------------------------------------------------------------
# STEP 1 : Validate RUNNING path
# ------------------------------------------------------------
if ! hdfs dfs -test -d "${RUNNING_PATH}"; then
  echo "ERROR: Running path not found: ${RUNNING_PATH}"
  exit 1
fi
echo "Running path exists"

# ------------------------------------------------------------
# STEP 2 : Pick .properties file from RUNNING folder
# ------------------------------------------------------------
PROP_COUNT=$(hdfs dfs -ls "${RUNNING_PATH}" | grep '\.properties$' | wc -l)

if [ "${PROP_COUNT}" -eq 0 ]; then
  echo "ERROR: No .properties file found in RUNNING folder"
  exit 1
elif [ "${PROP_COUNT}" -gt 1 ]; then
  echo "ERROR: Multiple .properties files found in RUNNING folder"
  echo "Only one running control file is expected"
  exit 1
fi

LATEST_PROP_FILE=$(hdfs dfs -ls "${RUNNING_PATH}" \
  | grep '\.properties$' \
  | awk '{print $8}')

echo "Running properties file: ${LATEST_PROP_FILE}"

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
# STEP 4 : Drop & recreate temp table (explicit DDL)
# ------------------------------------------------------------
hive -e "
DROP TABLE IF EXISTS ${HIVE_DB}.${TEMP_TABLE};

CREATE TABLE ${HIVE_DB}.${TEMP_TABLE} (
  flow_id   string,
  alim_date string
)
ROW FORMAT DELIMITED
FIELDS TERMINATED BY '|'
STORED AS INPUTFORMAT
'org.apache.hadoop.mapred.TextInputFormat'
OUTPUTFORMAT
'org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat';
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
echo " - Date picked from RUNNING folder"
echo " - Arrived flows updated"
echo " - Missing flows unchanged"
echo "===================================================="
