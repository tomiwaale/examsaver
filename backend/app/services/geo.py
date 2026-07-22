"""
Lightweight IP → country resolution for picking a user's billing currency.

We only need a coarse signal: is the user in Nigeria (bill in NGN) or somewhere
else (bill in USD)? Every function here is best-effort — any failure returns
None / the safe default so a geo lookup can never break /billing/status.

Resolved countries are cached per-IP in-process so the billing status hot path
(hit on every app open) doesn't call the geo service repeatedly; failures are
cached briefly so an outage can't turn into a request storm.
"""
from __future__ import annotations

import ipaddress
import time
from typing import Optional

import httpx

# Nigeria bills in Naira; everywhere else bills in USD. Defaulting the *unknown*
# case to NGN (our primary market) means a geo outage degrades gracefully — a
# Nigerian user still sees the right price, and Flutterwave can charge any card.
DEFAULT_CURRENCY = "NGN"

_SUCCESS_TTL = 12 * 3600   # a public IP's country is stable for a good while
_FAILURE_TTL = 300         # retry a failed/unavailable lookup soon, but not per-request
_cache: dict[str, tuple[Optional[str], float]] = {}


def client_ip_from_headers(
    x_forwarded_for: Optional[str], x_real_ip: Optional[str] = None
) -> Optional[str]:
    """
    Extract the originating client IP from proxy headers. Railway (and most
    reverse proxies) put the real client first in X-Forwarded-For:
    ``"client, proxy1, proxy2"``. ``request.client.host`` is Railway's internal
    proxy, so it is useless for geo — we must read the forwarded header.

    Returns a routable public IP string, or None when none is usable.
    """
    candidates: list[str] = []
    if x_forwarded_for:
        candidates.extend(part.strip() for part in x_forwarded_for.split(","))
    if x_real_ip:
        candidates.append(x_real_ip.strip())

    for cand in candidates:
        if not cand:
            continue
        # Strip an optional port (e.g. "1.2.3.4:5678"); bare IPv6 stays as-is.
        host = cand
        if host.count(":") == 1 and "." in host:
            host = host.rsplit(":", 1)[0]
        try:
            ip = ipaddress.ip_address(host)
        except ValueError:
            continue
        if ip.is_private or ip.is_loopback or ip.is_reserved or ip.is_link_local:
            continue
        return host
    return None


# Keyless, HTTPS, no-registration geo providers, tried in order. Each maps a
# JSON body to a 2-letter ISO country code. Two providers give redundancy if one
# is down or rate-limiting.
def _parse_country_is(body: dict) -> Optional[str]:
    return body.get("country")


def _parse_ipwhois(body: dict) -> Optional[str]:
    return body.get("country_code") if body.get("success") else None


_PROVIDERS = (
    ("https://api.country.is/{ip}", _parse_country_is),
    ("https://ipwho.is/{ip}", _parse_ipwhois),
)


def _normalize(code: Optional[str]) -> Optional[str]:
    if not isinstance(code, str):
        return None
    code = code.strip().upper()
    return code if len(code) == 2 and code.isalpha() else None


async def country_from_ip(ip: str, *, timeout: float = 2.0) -> Optional[str]:
    """
    Resolve a 2-letter ISO country code for an IP using free, keyless lookups.
    Best-effort and cached: returns None on any error/timeout so callers fall
    back safely.
    """
    if not ip:
        return None

    cached = _cache.get(ip)
    if cached is not None and cached[1] > time.monotonic():
        return cached[0]

    code: Optional[str] = None
    try:
        async with httpx.AsyncClient(timeout=timeout) as client:
            for url, parse in _PROVIDERS:
                try:
                    resp = await client.get(url.format(ip=ip))
                    resp.raise_for_status()
                    code = _normalize(parse(resp.json()))
                except Exception:
                    code = None
                if code:
                    break
    except Exception:
        code = None

    ttl = _SUCCESS_TTL if code else _FAILURE_TTL
    _cache[ip] = (code, time.monotonic() + ttl)
    return code


def currency_for_country(country_code: Optional[str]) -> str:
    """Nigeria bills in Naira; everywhere else bills in USD."""
    return "NGN" if (country_code or "").upper() == "NG" else "USD"
