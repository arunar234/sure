"""Fetch recent Amazon orders and payments with the amazon-orders library.

Run by AmazonAccount::AutoSync. Reads a JSON request on stdin:

    {"cookies": [{"name", "value", "domain", "path", "expires"}], "days": 30, "orders_filter": "last30"}

and writes one JSON object to stdout:

    {"status": "ok", "orders": [...], "transactions": [...], "cookies": [...]}
    {"status": "signed_out" | "blocked" | "error", "message": "..."}

The session lives in a private temporary directory for the run only; the
cookies Amazon rotated during it are returned so the caller can keep them.
"""
import json
import os
import sys
import tempfile


def main():
    request = json.load(sys.stdin)
    with tempfile.TemporaryDirectory(prefix="amazon-orders-") as home:
        os.chmod(home, 0o700)
        os.environ["HOME"] = home
        print(json.dumps(fetch(request, home), default=str))


def fetch(request, home):
    from amazonauth.exception import AmazonAuthChallengeUnsolvedError, AmazonAuthError, AmazonAuthSignInError
    from amazonorders.conf import AmazonOrdersConfig
    from amazonorders.orders import AmazonOrders
    from amazonorders.session import AmazonSession
    from amazonorders.transactions import AmazonTransactions

    jar = os.path.join(home, "cookies.json")
    # The cookies come from the app's Safari web view, so present as Safari.
    config = AmazonOrdersConfig(config_path=os.path.join(home, "config.yml"),
                                data={"cookie_jar_path": jar, "output_dir": home, "browser": "webkit"})
    if request.get("user_agent"):
        config.constants.BASE_HEADERS = {**config.constants.BASE_HEADERS, "User-Agent": request["user_agent"]}
    session = AmazonSession(config=config)

    try:
        session.import_cookies(request.get("cookies") or [], verify=True)
    except AmazonAuthChallengeUnsolvedError as e:
        return {"status": "blocked", "message": str(e)}
    except AmazonAuthSignInError as e:
        return {"status": "signed_out", "message": str(e)}
    except AmazonAuthError as e:
        if redirected_to_sign_in(session):
            return {"status": "signed_out", "message": "Amazon wants this login to sign in again."}
        return {"status": "error", "message": str(e)}

    try:
        orders = AmazonOrders(session).get_orders(time_filter=request.get("orders_filter") or "last30")
        transactions = AmazonTransactions(session).get_transactions(days=int(request.get("days") or 30))
    except AmazonAuthChallengeUnsolvedError as e:
        return {"status": "blocked", "message": str(e)}
    except AmazonAuthSignInError as e:
        return {"status": "signed_out", "message": str(e)}
    except Exception as e:  # a parsing failure shouldn't lose the rotated cookies
        return {"status": "error", "message": f"{type(e).__name__}: {e}", "cookies": read_jar(jar)}

    return {
        "status": "ok",
        "orders": [order.to_dict() for order in orders],
        "transactions": [transaction.to_dict() for transaction in transactions],
        "cookies": read_jar(jar),
    }


def redirected_to_sign_in(session):
    """Amazon sometimes sends a signed-out session to a JavaScript check on the way to sign-in."""
    try:
        response = session.session.get(session.config.constants.SESSION_CHECK_URL, allow_redirects=True, timeout=30)
    except Exception:
        return False
    url = response.url.lower()
    return "/ap/signin" in url or "ap%2fsignin" in url


def read_jar(path):
    if not os.path.exists(path):
        return []
    with open(path, encoding="utf-8") as f:
        return json.load(f)


if __name__ == "__main__":
    main()
