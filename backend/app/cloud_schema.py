"""Deliberate Supabase/PostgreSQL schema bootstrap for Nexus Family OS v2.8."""
from sqlalchemy import inspect, text
from .database import Base, engine, IS_SQLITE
from . import models  # noqa: F401 - registers all SQLAlchemy models

def main():
    if IS_SQLITE:
        raise SystemExit(
            "DATABASE_URL is SQLite. Refusing cloud bootstrap. "
            "Set backend/.env DATABASE_URL to the Supabase Session Pooler URL."
        )

    host = engine.url.host or ""
    print(f"Target database host: {host}")
    if "supabase" not in host and "pooler" not in host:
        answer=input("This does not look like a Supabase host. Continue? [y/N]: ").strip().lower()
        if answer!="y":
            raise SystemExit("Cancelled.")

    print("Testing PostgreSQL connection...")
    with engine.connect() as conn:
        version=conn.execute(text("select version()")).scalar_one()
        print("Connected:", version.split(",")[0])

    existing=set(inspect(engine).get_table_names())
    if existing:
        print(f"Existing public tables detected: {len(existing)}")
        print("No destructive operations will be performed.")

    print("Creating missing Nexus tables from SQLAlchemy models...")
    Base.metadata.create_all(bind=engine)

    tables=sorted(inspect(engine).get_table_names())
    print(f"Schema ready. Public tables: {len(tables)}")
    for name in tables:
        print(" -",name)

if __name__=="__main__":
    main()
