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
--   5. Both accounts operate independently. No ongoing sync.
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
-- WHAT YOU NEED TO DO MANUALLY ON PROD AFTER COPY:
--   - Recreate any UAT roles needed on Prod
--   - Grant those roles access to the copied databases
--   - Recreate any integrations (storage, API, notification) if needed
--   - Resume tasks that should run on Prod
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
    ALLOWED_DATABASES = <db_name_1>, <db_name_2>
    ALLOWED_ACCOUNTS = AAVAS.SNOWFLAKEPROD
    IGNORE EDITION CHECK;

-- Replace <db_name_1>, <db_name_2> with the actual database names to copy.
-- Run SHOW DATABASES; to see all available databases on UAT.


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
-- Databases are read-only at this point. Users can query freely.

SHOW DATABASES;

-- Spot-check row counts
-- SELECT COUNT(*) FROM <DB>.<SCHEMA>.<TABLE>;


-- ═══════════════════════════════════════════
-- STEP 6: BREAK REPLICATION (makes Prod read/write)
-- ═══════════════════════════════════════════

-- On TARGET (ZF35734) first:
DROP REPLICATION GROUP data_copy_group;

-- Then on SOURCE (FJ14306):
DROP REPLICATION GROUP data_copy_group;

-- Databases on Prod are now fully READ/WRITE and independent.


-- ═══════════════════════════════════════════
-- STEP 7: POST-COPY MANUAL TASKS (run on ZF35734)
-- ═══════════════════════════════════════════

-- 7a. Recreate roles from UAT (if needed)
-- CREATE ROLE <role_name>;
-- GRANT ROLE <role_name> TO ROLE <parent_role>;

-- 7b. Grant access on copied databases to Prod roles/users
-- GRANT USAGE ON DATABASE <db> TO ROLE <role_name>;
-- GRANT USAGE ON ALL SCHEMAS IN DATABASE <db> TO ROLE <role_name>;
-- GRANT SELECT ON ALL TABLES IN DATABASE <db> TO ROLE <role_name>;
-- GRANT ALL ON ALL TABLES IN DATABASE <db> TO ROLE <role_name>;  -- if read/write needed

-- 7c. Recreate integrations if the copied databases depend on them
-- (e.g., storage integrations for external stages, API integrations for external functions)
-- CREATE STORAGE INTEGRATION ...
-- CREATE API INTEGRATION ...
-- CREATE NOTIFICATION INTEGRATION ...

-- 7d. Resume tasks on Prod
-- SHOW TASKS IN ACCOUNT;
-- ALTER TASK <db>.<schema>.<task_name> RESUME;

-- 7e. (Optional) Suspend tasks on UAT if no longer needed
-- On SOURCE (FJ14306):
-- ALTER TASK <db>.<schema>.<task_name> SUSPEND;


-- ═══════════════════════════════════════════
-- DONE.
-- Prod (ZF35734) is live and independent.
-- UAT (FJ14306) is unchanged — suspend tasks when ready.
-- ═══════════════════════════════════════════
