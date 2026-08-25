"""Read-only Supabase/PostgreSQL connectivity check."""
from sqlalchemy import text
from .database import engine, IS_SQLITE

def main():
    print("Database mode:", "SQLite" if IS_SQLITE else "PostgreSQL")
    print("Host:", engine.url.host or "local")
    with engine.connect() as conn:
        print("Connection OK")
        print("Server time:", conn.execute(text("select current_timestamp")).scalar_one())

if __name__=="__main__":
    main()
