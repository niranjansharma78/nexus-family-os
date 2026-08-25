from sqlalchemy import inspect, text
from .database import engine, IS_SQLITE

def main():
    if IS_SQLITE:
        raise SystemExit("Refusing cloud member-onboarding migration against SQLite.")
    with engine.begin() as conn:
        cols={c["name"] for c in inspect(conn).get_columns("users")}
        if "profile_setup_completed" not in cols:
            print("Adding users.profile_setup_completed...")
            conn.execute(text(
                "ALTER TABLE users "
                "ADD COLUMN profile_setup_completed BOOLEAN NOT NULL DEFAULT TRUE"
            ))
        else:
            print("users.profile_setup_completed already exists.")
        conn.execute(text(
            "UPDATE users SET profile_setup_completed=TRUE "
            "WHERE profile_setup_completed IS NULL"
        ))
    print("Member onboarding migration complete.")

if __name__=="__main__":
    main()
