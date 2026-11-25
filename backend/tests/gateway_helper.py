"""Test helper: each business saves ITS OWN gateway keys (the platform has none)."""
KEY_ID = "rzp_test_ci00000000"
KEY_SECRET = "ci-key-secret-for-tests"
WEBHOOK_SECRET = "ci-webhook-secret-for-tests"
API = "/api/v1"


async def setup_gateway(client, token, key_secret=KEY_SECRET, webhook_secret=WEBHOOK_SECRET):
    r = await client.put(f"{API}/payments/gateway", headers={"Authorization": f"Bearer {token}"},
                         json={"provider": "RAZORPAY", "key_id": KEY_ID, "key_secret": key_secret, "webhook_secret": webhook_secret})
    assert r.status_code == 200, r.text
    return r.json()
