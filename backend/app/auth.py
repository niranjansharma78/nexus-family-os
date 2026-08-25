from datetime import datetime, timedelta, timezone
import os
import json
from urllib.request import Request, urlopen
from urllib.error import HTTPError, URLError

from jose import JWTError, jwt
from passlib.context import CryptContext
from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.orm import Session
from sqlalchemy import or_

from .database import get_db
from .models import User, Family, Category

# v2.7 legacy token support remains temporarily available during migration.
SECRET_KEY = os.getenv("LEGACY_JWT_SECRET", "change-this-in-production")
ALGORITHM = "HS256"
ACCESS_TOKEN_MINUTES = 60 * 24 * 7

SUPABASE_URL = os.getenv("SUPABASE_URL", "").rstrip("/")
SUPABASE_PUBLISHABLE_KEY = os.getenv("SUPABASE_PUBLISHABLE_KEY", "")
SUPABASE_ISSUER = f"{SUPABASE_URL}/auth/v1" if SUPABASE_URL else ""
SUPABASE_JWKS_URL = f"{SUPABASE_ISSUER}/.well-known/jwks.json" if SUPABASE_ISSUER else ""

pwd_context = CryptContext(schemes=["bcrypt"], deprecated="auto")
security = HTTPBearer()

_jwks_cache = None
_jwks_cached_at = None
_JWKS_CACHE_SECONDS = 600


def hash_password(password: str) -> str:
    return pwd_context.hash(password)


def verify_password(password: str, password_hash: str) -> bool:
    if not password_hash:
        return False
    return pwd_context.verify(password, password_hash)


def create_token(user_id: int) -> str:
    """Legacy v2.7 token. Kept only while existing pilot users are migrated."""
    expires = datetime.now(timezone.utc) + timedelta(minutes=ACCESS_TOKEN_MINUTES)
    return jwt.encode({"sub": str(user_id), "exp": expires}, SECRET_KEY, algorithm=ALGORITHM)


def _http_json(url: str, headers: dict | None = None):
    req = Request(url, headers=headers or {})
    try:
        with urlopen(req, timeout=8) as response:
            return json.loads(response.read().decode("utf-8"))
    except HTTPError as e:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Supabase session is not valid",
        ) from e
    except URLError as e:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Unable to reach Supabase Auth",
        ) from e


def _jwks():
    global _jwks_cache, _jwks_cached_at
    if not SUPABASE_JWKS_URL:
        return {"keys": []}
    now = datetime.now(timezone.utc)
    if (
        _jwks_cache is None
        or _jwks_cached_at is None
        or (now - _jwks_cached_at).total_seconds() > _JWKS_CACHE_SECONDS
    ):
        _jwks_cache = _http_json(SUPABASE_JWKS_URL)
        _jwks_cached_at = now
    return _jwks_cache


def _verify_supabase_token(token: str) -> dict:
    """
    Verify a Supabase access token.

    Preferred: local asymmetric JWT verification using project JWKS.
    Fallback: /auth/v1/user validation for projects still using legacy HS256 signing.
    """
    if not SUPABASE_URL or not SUPABASE_PUBLISHABLE_KEY:
        raise JWTError("Supabase auth is not configured")

    try:
        header = jwt.get_unverified_header(token)
        kid = header.get("kid")
        alg = header.get("alg")
        keys = _jwks().get("keys", [])
        key = next((k for k in keys if k.get("kid") == kid), None)
        if key and alg in {"ES256", "RS256"}:
            payload = jwt.decode(
                token,
                key,
                algorithms=[alg],
                audience="authenticated",
                issuer=SUPABASE_ISSUER,
                options={"verify_at_hash": False},
            )
            return payload
    except Exception:
        # Fall through to server validation.
        pass

    user = _http_json(
        f"{SUPABASE_URL}/auth/v1/user",
        headers={
            "apikey": SUPABASE_PUBLISHABLE_KEY,
            "Authorization": f"Bearer {token}",
        },
    )
    uid = user.get("id")
    if not uid:
        raise JWTError("Supabase user id missing")
    return {
        "sub": uid,
        "email": user.get("email"),
        "user_metadata": user.get("user_metadata") or {},
        "aud": "authenticated",
        "iss": SUPABASE_ISSUER,
    }


def _provision_cloud_user(db: Session, claims: dict) -> User:
    auth_user_id = str(claims.get("sub") or "")
    email = (claims.get("email") or "").strip().lower()
    meta = claims.get("user_metadata") or {}
    name = (
        meta.get("full_name")
        or meta.get("name")
        or (email.split("@")[0] if email else "Nexus User")
    )[:120]

    if not auth_user_id:
        raise HTTPException(status_code=401, detail="Supabase user id missing")

    # First preference: exact cloud identity.
    user = db.query(User).filter(User.auth_user_id == auth_user_id).first()
    if user:
        return user

    # Migration bridge: existing v2.7 account with the same verified email.
    if email:
        user = db.query(User).filter(User.email == email).first()
        if user:
            user.auth_user_id = auth_user_id
            db.commit()
            db.refresh(user)
            return user

    # Brand-new cloud user gets a private family workspace automatically.
    family_name=(meta.get("family_name") or f"{name}'s Family").strip()[:120]
    currency=(meta.get("currency_code") or "INR").upper()
    if currency not in {"INR","USD","GBP","EUR","AED"}:
        currency="INR"
    family=Family(name=family_name,currency_code=currency)
    db.add(family)
    db.flush()
    user = User(
        name=name,
        email=email or f"{auth_user_id}@nexus.local",
        auth_user_id=auth_user_id,
        password_hash="",
        family_id=family.id,
        is_admin=True,
        role="admin",
        subscription_plan="free",
    )
    db.add(user)
    db.flush()
    default_categories=[
        "Food","Groceries","Housing","Utilities","Transport","Healthcare",
        "Education","Insurance","Entertainment","Shopping","Travel","EMI / Loan","Other"
    ]
    db.add_all([Category(family_id=family.id,name=x) for x in default_categories])
    db.commit()
    db.refresh(user)
    return user


def _legacy_current_user(token: str, db: Session) -> User:
    payload = jwt.decode(token, SECRET_KEY, algorithms=[ALGORITHM])
    user_id = int(payload["sub"])
    user = db.get(User, user_id)
    if not user:
        raise JWTError("Legacy user not found")
    return user


def current_user(
    credentials: HTTPAuthorizationCredentials = Depends(security),
    db: Session = Depends(get_db),
) -> User:
    token = credentials.credentials

    # Production path: Supabase Auth.
    if SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY:
        try:
            claims = _verify_supabase_token(token)
            return _provision_cloud_user(db, claims)
        except HTTPException:
            raise
        except Exception:
            # During migration only, allow an existing v2.7 token to continue.
            if os.getenv("ALLOW_LEGACY_AUTH", "true").lower() not in {"1", "true", "yes"}:
                raise HTTPException(status_code=401, detail="Invalid Supabase session")

    try:
        return _legacy_current_user(token, db)
    except (JWTError, KeyError, ValueError):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid token",
        )
