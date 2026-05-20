-- ============================================================================
-- QUICKSTART: REPLICATE UAT → PROD (ONE-TIME DATA COPY)
-- ============================================================================
--
-- Source (UAT): FJ14306 (Org: AAVAS)
-- Target (Prod): ZF35734 / SNOWFLAKEPROD (Org: AAVAS)
-- Support Case: 01353005
--
-- WHAT HAPPENS:
--   1. Enable replication on both accounts
--   2. Copy all specified databases from UAT to Prod
--   3. Validate data on Prod (read-only during validation)
--   4. Drop replication group → Prod becomes read/write
--   5. Resume tasks IMMEDIATELY to avoid data gaps
--   6. Both accounts operate independently. No ongoing sync.
--
-- WHAT GETS COPIED:
--   ✓ Databases (includes tasks, streams, pipes, procedures, stages, UDFs)
--
-- WHAT DOES NOT GET COPIED:
--   ✗ Users (Prod keeps its own users)
--   ✗ Roles (must be manually recreated on Prod if needed)
--   ✗ Integrations (API, Storage, Notification, Security — none)
--   ✗ SSO / Active Directory config
--   ✗ Warehouses
--   ✗ Network Policies
--
-- ============================================================================


-- ═══════════════════════════════════════════
-- STEP 1: ENABLE REPLICATION (run as ORGADMIN in either account)
-- ═══════════════════════════════════════════

USE ROLE ORGADMIN;

SELECT SYSTEM$GLOBAL_ACCOUNT_SET_PARAMETER('AAVAS.FJ14306', 'ENABLE_ACCOUNT_DATABASE_REPLICATION', 'true');
SELECT SYSTEM$GLOBAL_ACCOUNT_SET_PARAMETER('AAVAS.SNOWFLAKEPROD', 'ENABLE_ACCOUNT_DATABASE_REPLICATION', 'true');


-- ═══════════════════════════════════════════
-- STEP 2: CREATE REPLICATION GROUP ON SOURCE (run on FJ14306)
-- ═══════════════════════════════════════════

USE ROLE ACCOUNTADMIN;

CREATE REPLICATION GROUP data_copy_group
    OBJECT_TYPES = DATABASES
    ALLOWED_DATABASES = <db_name_1>, <db_name_2>, <db_name_3>
    ALLOWED_ACCOUNTS = AAVAS.SNOWFLAKEPROD
    IGNORE EDITION CHECK;

-- To find all databases: SHOW DATABASES;
-- List every database name comma-separated (no quotes, no paths).
-- Exclude system DBs: SNOWFLAKE, SNOWFLAKE_SAMPLE_DATA
--
-- To ADD more databases later (full list replacement, not append):
-- ALTER REPLICATION GROUP data_copy_group
--     SET ALLOWED_DATABASES = DB_1, DB_2, DB_3, NEW_DB_4;


-- ═══════════════════════════════════════════
-- STEP 3: CREATE REPLICA ON TARGET (run on ZF35734)
-- ═══════════════════════════════════════════

USE ROLE ACCOUNTADMIN;

CREATE REPLICATION GROUP data_copy_group
    AS REPLICA OF AAVAS.FJ14306.data_copy_group;


-- ═══════════════════════════════════════════
-- STEP 4: RUN INITIAL SYNC (run on ZF35734)
-- ═══════════════════════════════════════════

ALTER REPLICATION GROUP data_copy_group REFRESH;

-- Monitor progress (run until complete)
SELECT phase_name, progress, details
FROM TABLE(INFORMATION_SCHEMA.REPLICATION_GROUP_REFRESH_PROGRESS('data_copy_group'));


-- ═══════════════════════════════════════════
-- STEP 5: VALIDATE (run on ZF35734)
-- ═══════════════════════════════════════════

SHOW DATABASES;
-- SELECT COUNT(*) FROM <DB>.<SCHEMA>.<TABLE>;


-- ═══════════════════════════════════════════
-- STEP 6: BREAK REPLICATION (makes Prod read/write)
-- ═══════════════════════════════════════════

-- On TARGET (ZF35734) first:
DROP REPLICATION GROUP data_copy_group;

-- Then on SOURCE (FJ14306):
DROP REPLICATION GROUP data_copy_group;


-- ═══════════════════════════════════════════
-- STEP 7: RESUME TASKS ON PROD — DO THIS IMMEDIATELY
-- ═══════════════════════════════════════════
-- Tasks arrive SUSPENDED. Resume them RIGHT AFTER breaking replication
-- to avoid missing incoming data.

-- 7a. Find all tasks
SHOW TASKS IN ACCOUNT;

-- 7b. Resume root tasks (parent tasks in task graphs)
-- Tasks must be resumed bottom-up: child tasks first, then root task.
-- But for standalone tasks, just resume directly:
ALTER TASK <db>.<schema>.<task_name> RESUME;

-- 7c. To resume ALL tasks in a specific database:
-- Execute for each task returned by SHOW TASKS:
-- ALTER TASK <db>.<schema>.<task_name> RESUME;

-- 7d. Verify tasks are running
SHOW TASKS IN ACCOUNT;
-- Check STATE column = 'started'


-- ═══════════════════════════════════════════
-- STEP 8: POST-COPY SETUP (run on ZF35734)
-- ═══════════════════════════════════════════

-- 8a. Recreate roles from UAT (if needed)
-- CREATE ROLE <role_name>;
-- GRANT ROLE <role_name> TO ROLE <parent_role>;

-- 8b. Grant access on copied databases to Prod roles/users
-- GRANT USAGE ON DATABASE <db> TO ROLE <role_name>;
-- GRANT USAGE ON ALL SCHEMAS IN DATABASE <db> TO ROLE <role_name>;
-- GRANT SELECT ON ALL TABLES IN DATABASE <db> TO ROLE <role_name>;

-- 8c. Recreate integrations if databases depend on them
-- CREATE STORAGE INTEGRATION ...
-- CREATE API INTEGRATION ...
-- CREATE NOTIFICATION INTEGRATION ...


-- ═══════════════════════════════════════════
-- STEP 9: SUSPEND TASKS ON UAT (run on FJ14306, when ready)
-- ═══════════════════════════════════════════

-- ALTER TASK <db>.<schema>.<task_name> SUSPEND;


-- ═══════════════════════════════════════════
-- DONE.
-- Prod (ZF35734) is live, tasks running, read/write.
-- UAT (FJ14306) untouched for 1 month, then sunset.
-- ═══════════════════════════════════════════
