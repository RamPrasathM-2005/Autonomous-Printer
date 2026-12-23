from fastapi import APIRouter, Depends, status, Request, Response
from sqlalchemy.orm import Session

from app.api.browser_session import deliver_tokens, resolve_refresh, cookie
from app.db.session import get_db
from app.db.models.user import User
from app.schemas.auth import (
    RegisterRequest,
    LoginRequest,
    TokenResponse,
    RefreshTokenRequest,
    UserResponse,
    SendOtpRequest,
    VerifyOtpRequest,
    StudentRegisterRequest,
    StudentLoginRequest,
    UpdateProfileRequest,
)
from app.schemas.common import MessageResponse
from app.services.auth_service import auth_service
from app.services.department_service import department_service
from app.schemas.department import PublicDepartmentItem
from typing import List
from app.config.settings import settings
from app.api.dependencies import get_current_user, get_current_admin

router = APIRouter(prefix="/api/auth", tags=["Authentication"])


async def throttle_auth(request: Request, db: Session = Depends(get_db)):
    if request.method != "POST":
        return
    from app.utils.rate_limit import auth_limiter
    address = request.client.host if request.client else "unknown"
    # Never trust a caller-supplied forwarded IP here. Nginx/Uvicorn handle the
    # explicitly trusted proxy configuration before request.client is populated.
    # Password endpoints stay strict. Student email codes are also limited per email
    # and per attempt, so a whole campus can share one address.
    if request.url.path.endswith(("/auth/login", "/auth/admin/login", "/auth/register")):
        auth_limiter.check(("auth-password-ip", address), 60, 60, db=db)
    else:
        auth_limiter.check(("auth-ip", address), settings.CAMPUS_REQUESTS_PER_MINUTE, 60, db=db)
    if request.url.path.endswith("/send-otp"):
        # Every code is a real email, and mail accounts have a daily sending limit.
        auth_limiter.check(("email-send-ip", address), settings.CAMPUS_EMAIL_CODES_PER_MINUTE, 60, db=db)
    if request.url.path.endswith(("/login", "/send-otp", "/verify-otp", "/signup", "/register")):
        try:
            body = await request.json()
        except ValueError:
            return
        email = str(body.get("email", "")).strip().lower() if isinstance(body, dict) else ""
        if email:
            auth_limiter.check((request.url.path, email), 10, 300, db=db)


router.dependencies.append(Depends(throttle_auth))

@router.get("/departments", response_model=List[PublicDepartmentItem])
def get_auth_departments(db: Session = Depends(get_db)):
    """
    Returns configured departments from DB for unauthenticated student registration.
    """
    return department_service.get_public_departments(db)

@router.post("/send-otp")
def send_otp(req: SendOtpRequest, db: Session = Depends(get_db)):
    target = req.email.strip()
    if not target:
        from app.utils.errors import AppException
        raise AppException(
            status_code=status.HTTP_400_BAD_REQUEST,
            error_code="EMAIL_REQUIRED",
            message="Email address is required to send verification code."
        )
    auth_service.send_email_otp(db, target, req.purpose or "login")
    return {
        "message": "Verification code sent successfully to your email.",
        "email": target
    }

@router.post("/verify-otp")
def verify_otp(req: VerifyOtpRequest, db: Session = Depends(get_db)):
    target = req.email.strip()
    if not target:
        from app.utils.errors import AppException
        raise AppException(
            status_code=status.HTTP_400_BAD_REQUEST,
            error_code="EMAIL_REQUIRED",
            message="Email address is required."
        )
    auth_service.verify_email_otp(target, req.otp, consume=False, db=db)
    return {"message": "Verification code is valid.", "valid": True}

@router.post("/student/signup", response_model=TokenResponse, status_code=status.HTTP_201_CREATED)
def student_signup(req: StudentRegisterRequest, request: Request, response: Response, db: Session = Depends(get_db)):
    user, access_token, refresh_token, expires_in = auth_service.student_register(db, req)
    access_token, refresh_token = deliver_tokens(request, response, access_token, refresh_token)
    return TokenResponse(
        access_token=access_token,
        refresh_token=refresh_token,
        token_type="Bearer",
        expires_in=expires_in,
        user=UserResponse.model_validate(user),
    )

@router.post("/student/login", response_model=TokenResponse)
def student_login(req: StudentLoginRequest, request: Request, response: Response, db: Session = Depends(get_db)):
    user, access_token, refresh_token, expires_in = auth_service.student_login(db, req)
    access_token, refresh_token = deliver_tokens(request, response, access_token, refresh_token)
    return TokenResponse(
        access_token=access_token,
        refresh_token=refresh_token,
        token_type="Bearer",
        expires_in=expires_in,
        user=UserResponse.model_validate(user),
    )

@router.post("/register", response_model=UserResponse, status_code=status.HTTP_201_CREATED)
def register_user(req: RegisterRequest, db: Session = Depends(get_db)):
    user = auth_service.register(db, req)
    return user

@router.post("/login", response_model=TokenResponse)
def login_user(req: LoginRequest, request: Request, response: Response, db: Session = Depends(get_db)):
    user, access_token, refresh_token, expires_in = auth_service.login(db, req, staff_assertion=request.headers.get("cf-access-jwt-assertion"))
    access_token, refresh_token = deliver_tokens(request, response, access_token, refresh_token)
    return TokenResponse(
        access_token=access_token,
        refresh_token=refresh_token,
        token_type="Bearer",
        expires_in=expires_in,
        user=UserResponse.model_validate(user),
    )

@router.post("/refresh", response_model=TokenResponse)
def refresh_token(req: RefreshTokenRequest, request: Request, response: Response, db: Session = Depends(get_db)):
    new_access_token, new_refresh_token, expires_in = auth_service.refresh_access_token(db, resolve_refresh(request, req.refresh_token))
    new_access_token, new_refresh_token = deliver_tokens(request, response, new_access_token, new_refresh_token)
    return TokenResponse(
        access_token=new_access_token,
        refresh_token=new_refresh_token,
        token_type="Bearer",
        expires_in=expires_in
    )

@router.post("/logout", response_model=MessageResponse)
def logout_user(req: RefreshTokenRequest, request: Request, response: Response, db: Session = Depends(get_db)):
    auth_service.logout(db, resolve_refresh(request, req.refresh_token))
    if req.refresh_token.startswith('browser-'):
        group = 'admin' if req.refresh_token == 'browser-admin-refresh' else 'student'
        cookie(response, group + '_access', '', 0)
        cookie(response, group + '_refresh', '', 0)
    return MessageResponse(message="Logged out successfully.")

@router.get("/me", response_model=UserResponse)
def get_current_user_profile(user: User = Depends(get_current_user)):
    return user

@router.put("/me", response_model=UserResponse)
def update_current_user_profile(
    req: UpdateProfileRequest,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    updated = auth_service.update_profile(db, user, req)
    return updated

@router.get("/admin/login", include_in_schema=False)
def staff_browser_entry():
    """A top-level navigation lets the Access provider finish its sign-in redirect."""
    from fastapi.responses import RedirectResponse
    from app.config.settings import settings
    return RedirectResponse(settings.ROOT_PATH.rstrip("/") + "/#/admin/login",
                            status_code=303, headers={"Cache-Control": "no-store"})


@router.post("/admin/login", response_model=TokenResponse)
def login_admin(req: LoginRequest, request: Request, response: Response, db: Session = Depends(get_db)):
    user, access_token, refresh_token, expires_in = auth_service.login(db, req, admin_only=True, staff_assertion=request.headers.get("cf-access-jwt-assertion"))
    access_token, refresh_token = deliver_tokens(request, response, access_token, refresh_token)
    return TokenResponse(
        access_token=access_token,
        refresh_token=refresh_token,
        expires_in=expires_in,
        user=UserResponse.model_validate(user)
    )

@router.get("/admin/me", response_model=UserResponse)
def get_admin_profile(user: User = Depends(get_current_admin)):
    return user
