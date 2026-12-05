"""Authentication utilities for the ingest backend.

Provides a simple function to extract the bearer token from the
`Authorization` header.
"""

def extract_token(authorization_header: str) -> str:
    """Return the token part of a header like ``"Bearer abc123"``.

    Raises:
        ValueError: If the header is missing or does not start with ``Bearer ``.
    """
    if not authorization_header:
        raise ValueError("Missing Authorization header")
    parts = authorization_header.split()
    if len(parts) != 2 or parts[0].lower() != "bearer":
        raise ValueError("Invalid Authorization header format")
    return parts[1]
