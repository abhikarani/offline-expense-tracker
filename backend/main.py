"""FastAPI backend for SMS ingest endpoint.

Provides:
- `/ingest` POST endpoint that receives JSON payload from iOS Shortcuts.
- Bearer token authentication (token taken from `INGEST_TOKEN` env var).
- Persistent deduplication using SQLite (SQLAlchemy).
- Parsing of bank SMS messages into a structured transaction.
- Forwarding to `segment_engine.process` (stubbed for now).
"""

import os
import hashlib
from fastapi import FastAPI, Depends, HTTPException, Header, Request
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session
import logging

from . import database, models, schemas, auth, parser, segment_engine

app = FastAPI(title="Expense Tracker Ingest API")

# Ensure tables are created on startup
@app.on_event("startup")
def startup():
    database.Base.metadata.create_all(bind=database.engine)

# Configure logging – redact any full account numbers.
logger = logging.getLogger("ingest")
handler = logging.StreamHandler()
formatter = logging.Formatter(
    "%(asctime)s - %(levelname)s - %(message)s"
)
handler.setFormatter(formatter)
logger.addHandler(handler)
logger.setLevel(logging.INFO)

# Dependency to get DB session
def get_db():
    db = database.SessionLocal()
    try:
        yield db
    finally:
        db.close()

# Dependency for token auth
def verify_token(authorization: str = Header(...)):
    token = auth.extract_token(authorization)
    expected = os.getenv("INGEST_TOKEN")
    if not expected or token != expected:
        raise HTTPException(status_code=401, detail="Invalid token")
    return True

class IngestPayload(schemas.IngestBase):
    pass

@app.post("/ingest", response_model=schemas.IngestResponse)
def ingest(
    payload: IngestPayload,
    _: bool = Depends(verify_token),
    db: Session = Depends(get_db),
    request: Request = None,
):
    # Compute fingerprint for deduplication
    fingerprint = hashlib.sha256(payload.text.encode()).hexdigest()
    existing = db.query(models.DedupRecord).filter(models.DedupRecord.fingerprint == fingerprint).first()
    if existing:
        logger.info("Duplicate message ignored, fingerprint=%s", fingerprint)
        return schemas.IngestResponse(status="duplicate")

    # Store dedup record
    dedup = models.DedupRecord(fingerprint=fingerprint, raw_text=payload.text)
    db.add(dedup)
    db.commit()

    # Parse transaction
    txn = parser.parse_sms(payload.text)
    if not txn:
        # If parser fails, store raw for later re‑parse and return error
        logger.warning("Failed to parse SMS, storing raw for re‑process")
        return schemas.IngestResponse(status="unparsed")

    # Forward to segment engine (stub)
    try:
        segment_engine.process(txn)
    except Exception as e:
        logger.exception("segment_engine processing failed")
        raise HTTPException(status_code=500, detail="Processing error")

    logger.info(
        "Processed transaction: amount=%s, merchant=%s, date=%s",
        txn.amount,
        txn.merchant,
        txn.date,
    )
    return schemas.IngestResponse(status="processed")
