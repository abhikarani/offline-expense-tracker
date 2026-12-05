"""Stub for the segment engine integration.

In the real application this would forward the processed Transaction to the
analytics / segmentation pipeline. For now it simply logs the received data.
"""

import logging
from .schemas import Transaction

logger = logging.getLogger("segment_engine")
handler = logging.StreamHandler()
handler.setFormatter(logging.Formatter("%(asctime)s - %(levelname)s - %(message)s"))
logger.addHandler(handler)
logger.setLevel(logging.INFO)

def process(txn: Transaction) -> None:
    """Process a transaction.

    This stub just logs the transaction. Replace with real integration.
    """
    logger.info("segment_engine received transaction: %s", txn.json())
