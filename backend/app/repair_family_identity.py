"""Repair stale family-person to login links after pre-Fix3 delete/unlink behavior."""
from sqlalchemy.orm import Session
from .database import SessionLocal
from .models import FamilyDependent, User, FamilyInvitation

def main():
    db:Session=SessionLocal()
    repaired=0
    cancelled=0
    try:
        deps=db.query(FamilyDependent).filter(FamilyDependent.linked_user_id!=None).all()
        for d in deps:
            u=db.query(User).filter(User.id==d.linked_user_id).first()
            if not u or u.family_id!=d.family_id:
                d.linked_user_id=None
                repaired+=1

        # Non-pending historical invitation states must never block new invitation creation.
        stale=db.query(FamilyInvitation).filter(
            FamilyInvitation.status.in_(["created","sent"])
        ).all()
        for inv in stale:
            inv.status="cancelled"
            cancelled+=1

        db.commit()
        print(f"Repaired stale family/login links: {repaired}")
        print(f"Cancelled stale invitation rows: {cancelled}")
        print("Family identity repair complete.")
    finally:
        db.close()

if __name__=="__main__":
    main()
