import os
from fastapi import Header, HTTPException
EXPECTED_ID = os.environ.get("CF_ACCESS_CLIENT_ID", "")
EXPECTED_SECRET = os.environ.get("CF_ACCESS_CLIENT_SECRET", "")

def verify_service_token(
    cf_access_client_id: str = Header(default=""),
    cf_access_client_secret: str = Header(default="")
):
    if not EXPECTED_ID or not EXPECTED_SECRET:
        return  # Auth disabled if env vars not set
    if cf_access_client_id != EXPECTED_ID or cf_access_client_secret != EXPECTED_SECRET:
        raise HTTPException(status_code=403, detail="Invalid service token")
