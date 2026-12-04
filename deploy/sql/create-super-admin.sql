-- Create one SUPER_ADMIN account in the Achuppori MySQL database.
--
-- The caller sets three session variables first (see the server runbook):
--   @email  login email, lower case
--   @name   display name
--   @hash   Argon2 hash made by the release image (never a plain password)
--
-- Safe to re-run: an existing email is left unchanged, and a value that is
-- not an Argon2 hash inserts nothing.

INSERT INTO users (email, full_name, password_hash, role, is_active, auth_version, created_at, updated_at)
SELECT LOWER(TRIM(@email)), @name, @hash, 'SUPER_ADMIN', 1, 0, UTC_TIMESTAMP(), UTC_TIMESTAMP()
FROM DUAL
WHERE @hash LIKE '$argon2id$%'
  AND NOT EXISTS (SELECT 1 FROM users WHERE email = LOWER(TRIM(@email)));

-- If that email already belongs to an ADMIN, promote it instead (uncomment):
-- UPDATE users SET role = 'SUPER_ADMIN', auth_version = auth_version + 1, updated_at = UTC_TIMESTAMP()
--  WHERE email = LOWER(TRIM(@email)) AND role = 'ADMIN';

-- Every account that can sign in to the admin console.
SELECT id, email, full_name, role, is_active, created_at
  FROM users
 WHERE role IN ('ADMIN', 'SUPER_ADMIN')
 ORDER BY id;
