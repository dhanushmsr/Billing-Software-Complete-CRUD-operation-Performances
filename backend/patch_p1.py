root = r"C:\Users\User\.gemini\antigravity\scratch\Billing-Software-Complete-CRUD-operation-Performances\backend"


def rw(rel, f):
    p = root + "\\" + rel
    s = open(p, encoding="utf-8").read().replace("\r\n", "\n")
    n = f(s)
    assert n != s, rel
    open(p, "w", encoding="utf-8", newline="\n").write(n)


def rep(s, old, new):
    assert old in s, "missing: " + old[:70]
    return s.replace(old, new, 1)


def pay(s):
    s = rep(s, "from app.api.deps import get_tenant_context, require_permission\n", "from app.api.deps import get_tenant_context, require_permission, require_vendor_owner\n")
    s = rep(s, "from app.services.payment_service import razorpay_adapter, PaymentConfigError\n",
            "from app.services import payment_service as ps\nfrom app.services.payment_service import PaymentConfigError\nfrom app.services.audit import append as _audit_append2\nfrom pydantic import BaseModel, Field\nfrom typing import Literal\n")

    # ---- create-order: use the business's own gateway ----
    s = rep(s, '''    try:
        order = await razorpay_adapter.create_order(''', '''    try:
        adapter = await ps.adapter_for_tenant(db, tenant_id)
        order = await adapter.create_order(''')
    s = rep(s, "currency=payload.currency.upper(), key_id=razorpay_adapter.key_id or \"\",", "currency=payload.currency.upper(), key_id=adapter.key_id,")
    s = rep(s, '''raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail="Online payments are not available right now.")''',
            '''raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail="Online payments are not set up for this business. Ask the owner to add payment gateway keys in payment settings.")''')

    # ---- verify ----
    s = rep(s, '''    if not razorpay_adapter.verify_payment_signature(payload.order_id, payload.payment_id, payload.signature):''', '''    try:
        adapter = await ps.adapter_for_tenant(db, tenant_id)
    except PaymentConfigError:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail="Online payments are not set up for this business.")
    if not adapter.verify_payment_signature(payload.order_id, payload.payment_id, payload.signature):''')

    # ---- webhook: per-business URL ----
    a = s.index('@router.post("/webhook/razorpay")')
    b = s.index("    try:\n        payload = json.loads(body)")
    s = s[:a] + '''@router.post("/webhook/razorpay/{token}", dependencies=[Depends(rate_limit("pay_webhook", 600, 60))])
async def razorpay_webhook(
    token: str,
    request: Request,
    x_razorpay_signature: str = Header(..., alias="X-Razorpay-Signature"),
    x_razorpay_event_id: Optional[str] = Header(None, alias="X-Razorpay-Event-Id"),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """
    Per-business webhook (the token in the URL selects the business and its signing secret).
    Order of checks: token -> signature -> parse -> replay claim -> payment must belong to THAT business
    -> amount/currency/invoice-state checks -> exactly-once settlement. A processing failure releases the claim
    so the gateway's retry can succeed. An unknown token looks exactly like a missing route.
    """
    found = await ps.gateway_for_webhook(db, token) if 8 <= len(token) <= 80 else None
    if not found:
        raise HTTPException(status_code=404, detail="Not found")
    tenant_id_hook, adapter = found
    body = await request.body()
    if not adapter.verify_webhook_signature(body, x_razorpay_signature):
        await _audit(db, tenant_id_hook, "WEBHOOK_HMAC_SIGNATURE_REJECTED", "Untrusted webhook rejected: signature mismatch.", "denied")
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid webhook cryptographic HMAC signature")

''' + s[b:]
    # scope event ids per business and payment lookup to the business that owns the webhook
    s = rep(s, '    event_id = x_razorpay_event_id or payload.get("id") or hashlib.sha256(body).hexdigest()',
            '    event_id = f"{tenant_id_hook}:" + (x_razorpay_event_id or payload.get("id") or hashlib.sha256(body).hexdigest())')
    s = rep(s, '            payment = await db.payments.find_one({"gateway_order_id": order_id})',
            '            payment = await db.payments.find_one({"gateway_order_id": order_id, "tenant_id": tenant_id_hook})')
    s = rep(s, '''await _audit(db, None, "WEBHOOK_UNKNOWN_ORDER", f"Event {event_id} references an unknown order.", "denied")''',
            '''await _audit(db, tenant_id_hook, "WEBHOOK_UNKNOWN_ORDER", f"Event {event_id[-12:]} references an unknown order.", "denied")''')

    s += '''

# ---------------- each business's own gateway settings ----------------

class GatewayConfig(BaseModel):
    provider: Literal["RAZORPAY"] = "RAZORPAY"
    key_id: str = Field(..., pattern=r"^rzp_(live|test)_[A-Za-z0-9]{6,40}$")
    key_secret: str = Field(..., min_length=8, max_length=100)
    webhook_secret: Optional[str] = Field(None, min_length=12, max_length=100,
                                          description="Leave empty to have one generated (shown once)")


def _gateway_view(doc: dict) -> dict:
    return {
        "configured": True, "provider": doc["provider"], "key_id": doc["key_id"],
        "mode": ps.RazorpayAdapter.mode_of(doc["key_id"]),
        "webhook_url_path": f"/api/v1/payments/webhook/razorpay/{doc['webhook_token']}",
        "updated_at": doc.get("updated_at"),
    }


@router.put("/gateway")
async def save_gateway(
    payload: GatewayConfig,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_vendor_owner),
):
    """
    Owner saves THEIR OWN gateway keys. The keys are checked with the provider, then stored encrypted; they can
    never be read back through the API. Returns the webhook address to register in the provider's dashboard and,
    if the secret was generated here, that secret (shown once).
    """
    if tenant_id == "platform":
        raise HTTPException(status_code=400, detail="Payment gateways belong to a business account.")
    try:
        await ps.RazorpayAdapter.validate_credentials(payload.key_id, payload.key_secret)
    except PaymentConfigError as e:
        raise HTTPException(status_code=400, detail=str(e))

    existing = await db.payment_gateways.find_one({"tenant_id": tenant_id, "provider": payload.provider})
    generated_secret = None
    webhook_secret = payload.webhook_secret
    if not webhook_secret:
        generated_secret = webhook_secret = ps.new_webhook_secret()
    now = datetime.now(timezone.utc)
    doc = {
        "tenant_id": tenant_id, "provider": payload.provider, "key_id": payload.key_id,
        "key_secret": ps.seal(tenant_id, payload.provider, "key_secret", payload.key_secret),
        "webhook_secret": ps.seal(tenant_id, payload.provider, "webhook_secret", webhook_secret),
        "webhook_token": existing["webhook_token"] if existing else ps.new_webhook_token(),
        "is_active": True, "updated_at": now, "updated_by": current_user["user_id"],
    }
    await db.payment_gateways.update_one({"tenant_id": tenant_id, "provider": payload.provider},
                                         {"$set": doc, "$setOnInsert": {"created_at": now}}, upsert=True)
    await _audit_append2(db, "audit_logs", {
        "tenant_id": tenant_id, "user_id": current_user["user_id"], "action": "PAYMENT_GATEWAY_SAVED", "resource": "payments",
        "outcome": "success", "details": f"{payload.provider} {ps.RazorpayAdapter.mode_of(payload.key_id)} keys saved", "created_at": now,
    })
    out = _gateway_view(doc)
    if generated_secret:
        out["webhook_secret_shown_once"] = generated_secret
    out["next_step"] = ("In your Razorpay dashboard (Settings > Webhooks) add this URL with your site's domain in front, "
                        "choose the payment.captured and payment.failed events, and use the webhook secret above.")
    return out


@router.get("/gateway")
async def get_gateway(
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_vendor_owner),
):
    doc = await db.payment_gateways.find_one({"tenant_id": tenant_id, "is_active": True})
    return _gateway_view(doc) if doc else {"configured": False}


@router.delete("/gateway")
async def delete_gateway(
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_vendor_owner),
):
    """Removes the stored keys and webhook address. Payments already recorded are untouched."""
    res = await db.payment_gateways.delete_many({"tenant_id": tenant_id})
    await _audit_append2(db, "audit_logs", {
        "tenant_id": tenant_id, "user_id": current_user["user_id"], "action": "PAYMENT_GATEWAY_REMOVED", "resource": "payments",
        "outcome": "success", "details": "Gateway keys removed", "created_at": datetime.now(timezone.utc),
    })
    return {"removed": res.deleted_count > 0}


@router.get("/methods")
async def payment_methods(
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("billing:read")),
):
    """What this business accepts: its own chosen offline methods plus online payments when a gateway is set up."""
    s = await db.tenant_settings.find_one({"tenant_id": tenant_id}) or {}
    offline = s.get("billing_settings", {}).get("payment_methods") or ["CASH", "UPI", "CARD", "BANK_TRANSFER"]
    gw = await db.payment_gateways.find_one({"tenant_id": tenant_id, "is_active": True})
    return {"offline_methods": offline, "online_gateway": gw["provider"] if gw else None}
'''
    return s


rw("app\\api\\v1\\endpoints\\payments.py", pay)

# ---- config: no platform-wide gateway credentials ----
def cfg(s):
    s = rep(s, '''    # --- Payments (no defaults; webhook verification fails closed when unset) -------
    RAZORPAY_KEY_ID: Optional[str] = None
    RAZORPAY_KEY_SECRET: Optional[str] = None
    RAZORPAY_WEBHOOK_SECRET: Optional[str] = None
''', '''    # --- Payments: the platform holds NO gateway credentials; each business saves its own (encrypted). ---
''')
    return s


rw("app\\core\\config.py", cfg)


def idx(s):
    return rep(s, "        await db.system_state.create_indexes", '''        await db.payment_gateways.create_indexes([
            IndexModel([("tenant_id", ASCENDING), ("provider", ASCENDING)], unique=True),
            IndexModel([("webhook_token", ASCENDING)], unique=True),
        ])
        await db.system_state.create_indexes''')


rw("app\\db\\mongodb.py", idx)

# ---- deploy config / docs ----
def ry(s):
    a = s.index("      - key: RAZORPAY_KEY_ID")
    b = s.index("      - key: RAZORPAY_WEBHOOK_SECRET") + len("      - key: RAZORPAY_WEBHOOK_SECRET\n        sync: false\n")
    return s[:a] + s[b:]


rw("render.yaml", ry)


def env(s):
    a = s.index("# Payments (Razorpay).")
    b = s.index("# Super Admin: NOT created")
    return s[:a] + "# Payments: there are NO platform-wide gateway keys. Each business owner enters their own gateway keys in the app\n# (Payment settings); they are stored encrypted per business. Dev/test only: RAZORPAY_MOCK_ORDERS=true fakes orders.\n\n" + s[b:]


rw(".env.example", env)
print("ok")
