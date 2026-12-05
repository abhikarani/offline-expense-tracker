"""SQLAlchemy models for the ingest backend.

DedupRecord stores a fingerprint of each raw SMS text to avoid processing the same message twice.
"""

from sqlalchemy import Column, Integer, String, DateTime, func
from .database import Base

class DedupRecord(Base):
    __tablename__ = "dedup_records"

    id = Column(Integer, primary_key=True, index=True)
    fingerprint = Column(String, unique=True, index=True, nullable=False)
    raw_text = Column(String, nullable=False)
    created_at = Column(DateTime(timezone=True), server_default=func.now())
