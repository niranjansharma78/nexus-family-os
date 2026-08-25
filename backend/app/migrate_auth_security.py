"""One-time v2.8 Auth/Security schema migration."""
from sqlalchemy import inspect, text
from .database import engine, IS_SQLITE

def main():
    if IS_SQLITE:
        raise SystemExit("Refusing cloud auth migration against SQLite.")

    with engine.begin() as conn:
        inspector = inspect(conn)
        if "users" not in inspector.get_table_names():
            raise SystemExit("Nexus cloud schema is not initialized yet.")

        cols = {c["name"] for c in inspector.get_columns("users")}
        if "auth_user_id" not in cols:
            print("Adding users.auth_user_id...")
            conn.execute(text("ALTER TABLE users ADD COLUMN auth_user_id VARCHAR(36)"))
        else:
            print("users.auth_user_id already exists.")

        conn.execute(text(
            "CREATE UNIQUE INDEX IF NOT EXISTS ix_users_auth_user_id "
            "ON users (auth_user_id) WHERE auth_user_id IS NOT NULL"
        ))
        print("Auth identity migration complete.")

if __name__=="__main__":
    main()
