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
--   2. Rename conflicting databases on Prod
--   3. Copy all specified databases from UAT to Prod
--   4. Validate data on Prod (read-only during validation)
--   5. Drop replication group → Prod becomes read/write
--   6. Resume tasks IMMEDIATELY to avoid data gaps
--   7. Both accounts operate independently. No ongoing sync.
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
-- STEP 2: IDENTIFY & RENAME CONFLICTING DATABASES (run on ZF35734)
-- ═══════════════════════════════════════════
-- Replication creates databases with the SAME name on target.
-- If a database with that name already exists on Prod, it will FAIL.
-- You must rename (or drop) conflicting databases on Prod first.

USE ROLE ACCOUNTADMIN;

-- 2a. List all databases on Prod
SHOW DATABASES;

-- 2b. Compare with UAT database list (run SHOW DATABASES on FJ14306 separately)

-- 2c. Rename every database on Prod that conflicts with a UAT database:
ALTER DATABASE SNOWFLAKE_LEARNING_DB RENAME TO SNOWFLAKE_LEARNING_DB_BACKUP;
-- ALTER DATABASE <DB_NAME> RENAME TO <DB_NAME>_BACKUP;
-- ALTER DATABASE <DB_NAME> RENAME TO <DB_NAME>_BACKUP;
-- ... repeat for each conflicting database

-- NOTE: If a Prod database does NOT need to come from UAT, you can skip
-- renaming it and just exclude it from ALLOWED_DATABASES in Step 3.


-- ═══════════════════════════════════════════
-- STEP 3: CREATE REPLICATION GROUP ON SOURCE (run on FJ14306)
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
-- STEP 4: CREATE REPLICA ON TARGET (run on ZF35734)
-- ═══════════════════════════════════════════

USE ROLE ACCOUNTADMIN;

CREATE REPLICATION GROUP data_copy_group
    AS REPLICA OF AAVAS.FJ14306.data_copy_group;


-- ═══════════════════════════════════════════
-- STEP 5: RUN INITIAL SYNC (run on ZF35734)
-- ═══════════════════════════════════════════

ALTER REPLICATION GROUP data_copy_group REFRESH;

-- Monitor progress (run until complete)
SELECT phase_name, progress, details
FROM TABLE(INFORMATION_SCHEMA.REPLICATION_GROUP_REFRESH_PROGRESS('data_copy_group'));


-- ═══════════════════════════════════════════
-- STEP 6: VALIDATE (run on ZF35734)
-- ═══════════════════════════════════════════

SHOW DATABASES;
-- SELECT COUNT(*) FROM <DB>.<SCHEMA>.<TABLE>;


-- ═══════════════════════════════════════════
-- STEP 7: BREAK REPLICATION (makes Prod read/write)
-- ═══════════════════════════════════════════

-- On TARGET (ZF35734) first:
DROP REPLICATION GROUP data_copy_group;

-- Then on SOURCE (FJ14306):
DROP REPLICATION GROUP data_copy_group;


-- ═══════════════════════════════════════════
-- STEP 8: RESUME TASKS ON PROD — DO THIS IMMEDIATELY
-- ═══════════════════════════════════════════
-- Tasks arrive SUSPENDED. Resume them RIGHT AFTER breaking replication
-- to avoid missing incoming data.

-- 8a. Find all tasks
SHOW TASKS IN ACCOUNT;

-- 8b. Resume tasks (no bulk command — must do one by one or use script below)
ALTER TASK <db>.<schema>.<task_name> RESUME;

-- 8c. Bulk resume all suspended tasks:
EXECUTE IMMEDIATE $$
DECLARE
    resume_sql STRING;
    c CURSOR FOR
        SELECT 'ALTER TASK ' || database_name || '.' || schema_name || '.' || name || ' RESUME' AS cmd
        FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));
BEGIN
    EXECUTE IMMEDIATE 'SHOW TASKS IN ACCOUNT';
    OPEN c;
    FOR rec IN c DO
        EXECUTE IMMEDIATE rec.cmd;
    END FOR;
END;
$$;

-- 8d. Verify tasks are running
SHOW TASKS IN ACCOUNT;
-- Check STATE column = 'started'


-- ═══════════════════════════════════════════
-- STEP 9: POST-COPY SETUP (run on ZF35734)
-- ═══════════════════════════════════════════

-- 9a. Recreate roles from UAT (if needed)
-- CREATE ROLE <role_name>;
-- GRANT ROLE <role_name> TO ROLE <parent_role>;

-- 9b. Grant access on copied databases to Prod roles/users
-- GRANT USAGE ON DATABASE <db> TO ROLE <role_name>;
-- GRANT USAGE ON ALL SCHEMAS IN DATABASE <db> TO ROLE <role_name>;
-- GRANT SELECT ON ALL TABLES IN DATABASE <db> TO ROLE <role_name>;

-- 9c. Recreate integrations if databases depend on them
-- CREATE STORAGE INTEGRATION ...
-- CREATE API INTEGRATION ...
-- CREATE NOTIFICATION INTEGRATION ...

-- 9d. Drop backup databases (once validated)
-- DROP DATABASE SNOWFLAKE_LEARNING_DB_BACKUP;
-- DROP DATABASE <DB_NAME>_BACKUP;


-- ═══════════════════════════════════════════
-- STEP 10: SUSPEND TASKS ON UAT (run on FJ14306, when ready to sunset)
-- ═══════════════════════════════════════════

-- ALTER TASK <db>.<schema>.<task_name> SUSPEND;


-- ═══════════════════════════════════════════
-- DONE.
-- Prod (ZF35734) is live, tasks running, read/write.
-- UAT (FJ14306) untouched for 1 month, then sunset.
-- Backup databases on Prod can be dropped after validation.
-- ═══════════════════════════════════════════
