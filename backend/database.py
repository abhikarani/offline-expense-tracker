"""SQLAlchemy database setup for the FastAPI backend.

We use SQLite for simplicity (file `ingest.db` in the project root).
The same engine can be swapped for Postgres by changing the URL.
"""

from sqlalchemy import create_engine
from sqlalchemy.ext.declarative import declarative_base
from sqlalchemy.orm import sessionmaker

import os

DATABASE_URL = os.getenv("INGEST_DATABASE_URL", "sqlite:///./ingest.db")

engine = create_engine(
    DATABASE_URL,
    connect_args={"check_same_thread": False} if DATABASE_URL.startswith("sqlite") else {},
)

SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

Base = declarative_base()
