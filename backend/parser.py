"""SMS parser for bank transaction messages.

The parser first attempts a series of regular‑expression patterns for known
bank SMS formats. If none match, it falls back to a simple heuristic or
returns ``None`` so the caller can store the raw message for later manual
processing.

Only a few example patterns are provided – you can extend them for other
banks.
"""

import re
from datetime import datetime
from typing import Optional

from .schemas import Transaction

# Example regex for a generic bank SMS like:
# "INR 1,234.56 debited from XXXX1234 on 2023-09-15 14:23 at AMAZON"
_GENERIC_PATTERN = re.compile(
    r"(?P<currency>[A-Z]{3})\s+(?P<amount>[\d,]+\.\d{2})\s+(?P<direction>debited|credited)"
    r"\s+from\s+XXXX(?P<last4>\d{4})\s+on\s+(?P<date>\d{4}-\d{2}-\d{2})"
    r"\s+(?P<time>\d{2}:\d{2})\s+at\s+(?P<merchant>.+)",
    re.IGNORECASE,
)

def _parse_generic(text: str) -> Optional[Transaction]:
    m = _GENERIC_PATTERN.search(text)
    if not m:
        return None
    amount = float(m.group("amount").replace(",", ""))
    dt = datetime.fromisoformat(f"{m.group('date')}T{m.group('time')}")
    direction = "debit" if m.group("direction").lower() == "debited" else "credit"
    return Transaction(
        amount=amount,
        currency=m.group("currency").upper(),
        merchant=m.group("merchant").strip(),
        date=dt,
        card_last4=m.group("last4"),
        direction=direction,
    )

# Add more bank‑specific patterns here as needed
_PATTERNS = [_parse_generic]

def parse_sms(text: str) -> Optional[Transaction]:
    """Parse a raw SMS message into a :class:`Transaction`.

    Returns ``None`` if no pattern matches – the caller can then store the
    raw text for later manual parsing or an LLM‑based fallback.
    """
    for parser in _PATTERNS:
        txn = parser(text)
        if txn:
            return txn
    return None
