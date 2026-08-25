"""One-time v2.8 family entitlement migration."""
from sqlalchemy import inspect, text
from .database import engine, IS_SQLITE

def main():
    if IS_SQLITE:
        raise SystemExit("Refusing family-entitlement migration against SQLite.")
    with engine.begin() as conn:
        family_cols={c["name"] for c in inspect(conn).get_columns("families")}
        if "subscription_plan" not in family_cols:
            print("Adding families.subscription_plan...")
            conn.execute(text(
                "ALTER TABLE families "
                "ADD COLUMN subscription_plan VARCHAR(20) NOT NULL DEFAULT 'free'"
            ))
        else:
            print("families.subscription_plan already exists.")

        # Preserve pilot entitlements: take the highest existing user plan in each family.
        # ai > plus > free.
        conn.execute(text("""
            UPDATE families f
            SET subscription_plan = CASE
                WHEN EXISTS (
                    SELECT 1 FROM users u
                    WHERE u.family_id=f.id AND LOWER(COALESCE(u.subscription_plan,'free'))='ai'
                ) THEN 'ai'
                WHEN EXISTS (
                    SELECT 1 FROM users u
                    WHERE u.family_id=f.id AND LOWER(COALESCE(u.subscription_plan,'free'))='plus'
                ) THEN 'plus'
                ELSE COALESCE(NULLIF(LOWER(f.subscription_plan),''),'free')
            END
        """))
    print("Family entitlement migration complete.")

if __name__=="__main__":
    main()
