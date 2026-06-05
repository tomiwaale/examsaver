from fastapi import APIRouter, Depends, HTTPException, status
from supabase import acreate_client

from app.api.dependencies import AuthUser, get_current_user
from app.core.config import settings

router = APIRouter()


@router.delete("/me", status_code=status.HTTP_204_NO_CONTENT)
async def delete_account(current_user: AuthUser = Depends(get_current_user)):
    try:
        sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
        await sb.auth.admin.delete_user(current_user.id)
    except Exception as exc:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to delete account: {exc}",
        )
