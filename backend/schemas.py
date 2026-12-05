"""Pydantic schemas for the ingest API.

- ``IngestBase``: payload sent by the iOS Shortcut.
- ``IngestResponse``: simple status response.
- ``Transaction``: structured transaction that the segment engine expects.
"""

from datetime import datetime
from typing import Literal, Optional

from pydantic import BaseModel, Field, validator

class IngestBase(BaseModel):
    source: Literal["sms"] = Field(..., description="Message source identifier")
    text: str = Field(..., description="Raw SMS message body")
    timestamp: datetime = Field(..., description="ISO‑8601 timestamp of receipt")

class IngestResponse(BaseModel):
    status: Literal["processed", "duplicate", "unparsed"] = Field(..., description="Result of ingest")

class Transaction(BaseModel):
    amount: float = Field(..., description="Transaction amount in numeric form")
    currency: str = Field(..., description="Three‑letter currency code, e.g. USD, INR")
    merchant: str = Field(..., description="Merchant or description string")
    date: datetime = Field(..., description="Date and time of the transaction")
    card_last4: Optional[str] = Field(None, description="Last four digits of the card used")
    direction: Literal["debit", "credit"] = Field(..., description="Whether money left or entered the account")

    @validator("currency")
    def upper_currency(cls, v: str) -> str:
        return v.upper()
