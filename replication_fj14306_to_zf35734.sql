-- ============================================================================
-- QUICKSTART: REPLICATE UAT → PROD (ONE-TIME DATA COPY)
-- ============================================================================
--
-- Source (UAT): FJ14306
-- Target (Prod): ZF35734
-- Support Case: 01353005
--
-- WHAT HAPPENS:
--   1. Copy all data from UAT to Prod
--   2. Prod users work on cloned copies (read/write) for ~1 month
--   3. UAT stays live with tasks running (source of truth, no double cost)
--   4. At end of month: break replication, Prod takes over fully
--
-- WHAT GETS COPIED:
--   ✓ All databases (includes tasks, streams, pipes, procedures, stages)
--   ✓ Roles and grants
--   ✓ Integrations (API, Storage, Notification)
--
-- WHAT DOES NOT GET COPIED:
--   ✗ Users (Prod keeps its own users)
--   ✗ SSO / Active Directory config
--   ✗ Warehouses
--   ✗ Network Policies
--
-- COST DURING PARALLEL MONTH:
--   - Tasks run ONLY on UAT (1x compute, not 2x)
--   - Clones are zero-copy (no extra storage until data changes)
--   - Replication transfer: delta only (minimal)
--
-- ============================================================================


-- ═══════════════════════════════════════════
-- PART A: SETUP (Day 0 — after Support enables the flag)
-- ═══════════════════════════════════════════


-- ── A1. RUN ON SOURCE (FJ14306) ──

USE ROLE ACCOUNTADMIN;

-- Confirm replication is enabled
SHOW REPLICATION ACCOUNTS;

-- Create the replication group
CREATE FAILOVER GROUP MIGRATION_FG
    OBJECT_TYPES = DATABASES, ROLES, INTEGRATIONS
    ALLOWED_INTEGRATION_TYPES = API INTEGRATIONS, STORAGE INTEGRATIONS, NOTIFICATION INTEGRATIONS
    ALLOWED_ACCOUNTS = ZF35734
    REPLICATION_SCHEDULE = '60 MINUTE';


-- ── A2. RUN ON TARGET (ZF35734) ──

USE ROLE ACCOUNTADMIN;

-- Link to the source replication group
CREATE FAILOVER GROUP MIGRATION_FG
    AS REPLICA OF FJ14306.MIGRATION_FG;

-- Start the first sync (this copies everything)
ALTER FAILOVER GROUP MIGRATION_FG REFRESH;

-- Check progress (run this until it shows complete)
SELECT phase_name, progress, details
FROM TABLE(INFORMATION_SCHEMA.REPLICATION_GROUP_REFRESH_PROGRESS('MIGRATION_FG'));


-- ── A3. VALIDATE (on TARGET: ZF35734) ──

SHOW DATABASES;
SHOW ROLES;
SHOW INTEGRATIONS;
-- Spot-check: SELECT COUNT(*) FROM <DB>.<SCHEMA>.<TABLE>;


-- ── A4. CREATE CLONES FOR PROD USERS (on TARGET: ZF35734) ──
-- Clones are instant, zero-cost, and fully read/write.
-- Replace <DB_NAME> with each replicated database name.

CREATE DATABASE <DB_NAME>_ACTIVE CLONE <DB_NAME>;

-- Example:
-- CREATE DATABASE ANALYTICS_DB_ACTIVE CLONE ANALYTICS_DB;
-- CREATE DATABASE SALES_DB_ACTIVE CLONE SALES_DB;


-- ── A5. GRANT ACCESS TO PROD USERS (on TARGET: ZF35734) ──

-- GRANT ROLE <replicated_role> TO USER <existing_prod_user>;
-- GRANT USAGE ON DATABASE <DB_NAME>_ACTIVE TO ROLE <role>;


-- ═══════════════════════════════════════════
-- PART B: PARALLEL RUN (~1 month)
-- ═══════════════════════════════════════════
--
--   UAT (FJ14306)              Prod (ZF35734)
--   ─────────────              ──────────────
--   Tasks RUNNING              Tasks SUSPENDED (no cost)
--   Read/Write                 Users work on _ACTIVE clones (read/write)
--   Source of truth            Replicas auto-sync every 60 min
--
-- IF SOMETHING GOES WRONG ON PROD — just re-clone:
--   DROP DATABASE <DB_NAME>_ACTIVE;
--   CREATE DATABASE <DB_NAME>_ACTIVE CLONE <DB_NAME>;
--


-- ═══════════════════════════════════════════
-- PART C: CUTOVER (End of month)
-- ═══════════════════════════════════════════


-- ── C1. FINAL SYNC (on TARGET: ZF35734) ──

ALTER FAILOVER GROUP MIGRATION_FG REFRESH;

-- Wait for completion
SELECT phase_name, progress, details
FROM TABLE(INFORMATION_SCHEMA.REPLICATION_GROUP_REFRESH_PROGRESS('MIGRATION_FG'));


-- ── C2. DROP CLONES (on TARGET: ZF35734) ──

DROP DATABASE <DB_NAME>_ACTIVE;
-- Repeat for each clone


-- ── C3. BREAK REPLICATION ──

-- On TARGET (ZF35734):
DROP FAILOVER GROUP MIGRATION_FG;

-- On SOURCE (FJ14306):
DROP FAILOVER GROUP MIGRATION_FG;

-- Replicated databases on Prod are now READ/WRITE.


-- ── C4. RESUME TASKS ON PROD (on TARGET: ZF35734) ──

-- SHOW TASKS IN ACCOUNT;
-- ALTER TASK <db>.<schema>.<task_name> RESUME;


-- ── C5. STOP TASKS ON UAT (on SOURCE: FJ14306) ──

-- ALTER TASK <db>.<schema>.<task_name> SUSPEND;


-- ═══════════════════════════════════════════
-- DONE. Both accounts are now independent.
-- Prod is live. UAT is a frozen snapshot.
-- Decommission UAT when ready.
-- ═══════════════════════════════════════════
