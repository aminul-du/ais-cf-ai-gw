import json, os
from pathlib import Path
from typing import Optional
from fastapi import FastAPI, Header, HTTPException, Depends
from pydantic import BaseModel

DATA_DIR = Path("/opt/mcore/AIS-ENG/engine/mcp/data")
DATA_DIR.mkdir(parents=True, exist_ok=True)
KB_FILE = DATA_DIR / "knowledge_hub.json"
if not KB_FILE.exists(): KB_FILE.write_text("[]", encoding="utf-8")

app = FastAPI(title="MCore AI Ops MCP", version="4.0.0")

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

@app.get("/mcp/ops/health")
def health(): return {"status": "ok", "service": "mcore-mcp-aiops", "port": 18089}

@app.post("/mcp/ops")
def mcp_ops_rpc(req: RpcReq, _=Depends(verify_service_token)):
    if req.method == "tools/call":
        q = (req.params or {}).get("arguments", {}).get("query", "")
        items = json.loads(KB_FILE.read_text(encoding="utf-8"))
        matches = [i for i in items if q.lower() in i["title"].lower() or q.lower() in i["content"].lower()][:5]
        return {"jsonrpc": "2.0", "id": req.id, "result": {"content": [{"type": "text", "text": json.dumps(matches)}]}}
    return {"jsonrpc": "2.0", "id": req.id, "result": {"status": "ready"}}
