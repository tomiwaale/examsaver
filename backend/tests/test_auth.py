"""Checking access tokens without asking Supabase Auth each time.

The project signs tokens with ES256 and the check only knew HS256, so every
request went to Supabase Auth over the network, and an expired token came back
as "Invalid token" — the message a user saw on an upload after the app had
been in the background.
"""
import hashlib
import hmac
import json
import time
import unittest
from types import SimpleNamespace
from unittest.mock import patch

import httpx
import jwt
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec
from fastapi import HTTPException
from fastapi.security import HTTPAuthorizationCredentials
from gotrue.errors import AuthApiError, AuthRetryableError

from app.api import dependencies as deps
from app.core import signing_keys as sk

_KID = "test-key-1"
_USER_ID = "8b7a3c1e-0000-4000-8000-000000000001"


def _key_pair():
    private = ec.generate_private_key(ec.SECP256R1())
    jwk = json.loads(jwt.algorithms.ECAlgorithm.to_jwk(private.public_key()))
    return private, jwk


_PRIVATE, _JWK = _key_pair()
_OTHER_PRIVATE, _ = _key_pair()


def _token(*, private=_PRIVATE, kid=_KID, expires_in=3600, **claims):
    now = int(time.time())
    payload = {
        "sub": _USER_ID,
        "aud": "authenticated",
        "role": "authenticated",
        "email": "student@example.com",
        "iat": now,
        "exp": now + expires_in,
        **claims,
    }
    return jwt.encode(payload, private, algorithm="ES256", headers={"kid": kid})


def _creds(token):
    return HTTPAuthorizationCredentials(scheme="Bearer", credentials=token)


class _Auth:
    """Stands in for `sb.auth`, counting how often it is asked."""

    def __init__(self, result=None, error=None):
        self.result, self.error, self.calls = result, error, 0

    async def get_user(self, _token):
        self.calls += 1
        if self.error:
            raise self.error
        return self.result


class GetCurrentUserTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        sk._keys, sk._fetched_at, sk._attempted_at = {}, None, None
        sk._last_attempt_failed = False
        self.fetches = 0

        async def fetch():
            self.fetches += 1
            return {_KID: jwt.PyJWK.from_dict({**_JWK, "kid": _KID})}

        self.auth = _Auth(error=AuthApiError("invalid JWT", 403, None))
        sb = SimpleNamespace(auth=self.auth)

        async def get_supabase():
            return sb

        for patcher in (
            patch.object(sk, "_fetch", fetch),
            patch.object(deps, "get_supabase", get_supabase),
        ):
            patcher.start()
            self.addCleanup(patcher.stop)

    async def _reject(self, token):
        with self.assertRaises(HTTPException) as ctx:
            await deps.get_current_user(_creds(token))
        return ctx.exception

    async def test_a_good_es256_token_is_accepted_without_asking_supabase(self):
        user = await deps.get_current_user(_creds(_token()))

        self.assertEqual(user.id, _USER_ID)
        self.assertEqual(user.email, "student@example.com")
        self.assertEqual(self.auth.calls, 0)

    async def test_an_expired_token_says_so(self):
        exc = await self._reject(_token(expires_in=-60))

        self.assertEqual(exc.status_code, 401)
        self.assertEqual(exc.detail, "Token has expired")
        self.assertEqual(self.auth.calls, 0)

    async def test_a_token_signed_with_another_key_is_refused(self):
        exc = await self._reject(_token(private=_OTHER_PRIVATE))

        self.assertEqual(exc.status_code, 401)
        self.assertEqual(exc.detail, "Invalid token")

    async def test_the_keys_are_fetched_once_and_then_cached(self):
        for _ in range(5):
            await deps.get_current_user(_creds(_token()))
        self.assertEqual(self.fetches, 1)

    async def test_an_unknown_kid_refetches_at_most_every_30_seconds(self):
        clock = [1000.0]
        with patch.object(sk.time, "monotonic", lambda: clock[0]):
            await deps.get_current_user(_creds(_token()))  # warm the cache
            for _ in range(5):
                await self._reject(_token(kid="made-up"))
            self.assertEqual(self.fetches, 1, "no refetch straight after a fetch")

            clock[0] += 31
            for _ in range(5):
                await self._reject(_token(kid="made-up"))
            self.assertEqual(self.fetches, 2, "one refetch per window, however many tokens")

    async def test_keys_unreachable_falls_back_to_supabase(self):
        async def unreachable():
            raise OSError("network is down")

        self.auth.error = None
        self.auth.result = SimpleNamespace(
            user=SimpleNamespace(id=_USER_ID, email="student@example.com", role="authenticated")
        )
        with patch.object(sk, "_fetch", unreachable):
            user = await deps.get_current_user(_creds(_token()))

        self.assertEqual(user.id, _USER_ID)
        self.assertEqual(self.auth.calls, 1)

    async def test_supabase_unreachable_is_a_503_not_a_bad_token(self):
        self.auth.error = AuthRetryableError("connection reset", 0)

        exc = await self._reject(_token(kid="made-up"))

        self.assertEqual(exc.status_code, 503)
        self.assertEqual(self.auth.calls, 2, "one retry before giving up")

    async def test_a_single_supabase_blip_is_retried(self):
        user = SimpleNamespace(id=_USER_ID, email="student@example.com", role="authenticated")
        outcomes = [AuthRetryableError("", 0), SimpleNamespace(user=user)]

        async def get_user(_token):
            self.auth.calls += 1
            outcome = outcomes.pop(0)
            if isinstance(outcome, Exception):
                raise outcome
            return outcome

        self.auth.get_user = get_user
        result = await deps.get_current_user(_creds(_token(kid="made-up")))

        self.assertEqual(result.id, _USER_ID)
        self.assertEqual(self.auth.calls, 2)

    async def test_a_failed_key_fetch_is_retried_after_5_seconds_not_30(self):
        clock = [1000.0]
        failing = [True]

        async def flaky_fetch():
            self.fetches += 1
            if failing[0]:
                raise OSError("network is unreachable")
            return {_KID: jwt.PyJWK.from_dict({**_JWK, "kid": _KID})}

        self.auth.error = AuthApiError("invalid JWT", 403, None)
        with patch.object(sk, "_fetch", flaky_fetch), \
                patch.object(sk.time, "monotonic", lambda: clock[0]):
            await self._reject(_token())           # fetch fails, falls back
            await self._reject(_token())           # held: no refetch yet
            self.assertEqual(self.fetches, 1)

            failing[0] = False
            clock[0] += 6
            user = await deps.get_current_user(_creds(_token()))

        self.assertEqual(user.id, _USER_ID)
        self.assertEqual(self.fetches, 2)

    async def test_warm_loads_the_keys_before_the_first_request(self):
        await sk.warm()
        await deps.get_current_user(_creds(_token()))

        self.assertEqual(self.fetches, 1, "the request used what warm() loaded")
        self.assertEqual(self.auth.calls, 0)

    async def test_warm_never_raises(self):
        async def unreachable():
            raise OSError("network is down")

        with patch.object(sk, "_fetch", unreachable):
            with self.assertLogs(sk.logger, "WARNING"):
                await sk.warm()


class DescribeTests(unittest.TestCase):
    def test_an_empty_timeout_still_names_itself(self):
        try:
            try:
                raise httpx.ConnectTimeout("")
            except httpx.ConnectTimeout:
                raise AuthRetryableError("", 0)
        except AuthRetryableError as exc:
            self.assertEqual(deps._describe(exc), "AuthRetryableError (from ConnectTimeout)")

    async def test_an_hs256_token_cannot_pass_as_signed_by_the_public_key(self):
        # Algorithm confusion: an HMAC over the token that uses the public
        # key's bytes as the secret. PyJWT will not build one, so by hand.
        public_pem = _PRIVATE.public_key().public_bytes(
            serialization.Encoding.PEM,
            serialization.PublicFormat.SubjectPublicKeyInfo,
        )
        header = _b64({"alg": "HS256", "typ": "JWT", "kid": _KID})
        body = _b64({"sub": _USER_ID, "aud": "authenticated", "exp": int(time.time()) + 3600})
        signing_input = header + b"." + body
        signature = jwt.utils.base64url_encode(
            hmac.new(public_pem, signing_input, hashlib.sha256).digest()
        )
        forged = (signing_input + b"." + signature).decode()

        exc = await self._reject(forged)

        self.assertEqual(exc.status_code, 401)


def _b64(obj):
    return jwt.utils.base64url_encode(json.dumps(obj).encode())

if __name__ == "__main__":
    unittest.main()
