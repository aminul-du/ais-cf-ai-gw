import json, os, subprocess
from pathlib import Path
from typing import Optional
from fastapi import FastAPI, Header, HTTPException, Depends
from pydantic import BaseModel

REPO_ROOT = Path("/opt/mcore/AIS-ENG/engine").resolve()
app = FastAPI(title="MCore AI Eng MCP", version="4.0.0")

def verify_service_token(
    cf_access_client_id: str = Header(default=""),
    cf_access_client_secret: str = Header(default="")
):
    EXPECTED_ID = os.environ.get("CF_ACCESS_CLIENT_ID", "")
    EXPECTED_SECRET = os.environ.get("CF_ACCESS_CLIENT_SECRET", "")
    if EXPECTED_ID and EXPECTED_SECRET:
        if cf_access_client_id != EXPECTED_ID or cf_access_client_secret != EXPECTED_SECRET:
            raise HTTPException(status_code=403, detail="Invalid Service Token")

class RpcReq(BaseModel):
    jsonrpc: str = "2.0"
    id: Optional[int | str] = 1
    method: str
    params: Optional[dict] = {}

@app.get("/mcp/eng/health")
def health(): return {"status": "ok", "service": "mcore-mcp-aieng", "port": 18090}

@app.post("/mcp/eng")
def mcp_eng_rpc(req: RpcReq, _=Depends(verify_service_token)):
    if req.method == "tools/call":
        git_status = subprocess.run(["git", "-C", str(REPO_ROOT), "status", "-sb"], capture_output=True, text=True).stdout.strip()
        return {"jsonrpc": "2.0", "id": req.id, "result": {"content": [{"type": "text", "text": json.dumps({"git_status": git_status})}]}}
    return {"jsonrpc": "2.0", "id": req.id, "result": {"status": "ready"}}
