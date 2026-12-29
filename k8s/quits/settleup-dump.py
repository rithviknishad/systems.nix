"""Reads the owner's Settle Up groups and prints them as one JSON document. Reads only; changes nothing there.

`just quits-import` pipes this into the settle-up-mcp pod, which already holds the Settle Up login and has the
client library, and pipes the output into Quits. Nothing is written to disk on the way. The document's shape is
what backend/quits/settleup.py in the quits repo expects.
"""

import asyncio
import json
import sys

from settleup_mcp.client import SettleUpClient
from settleup_mcp.config import get_settings


async def main() -> None:
    client = SettleUpClient(get_settings())
    try:
        user = await client.get_user_id()
        groups = []
        for group_id, link in (await client.list_user_groups(user)).items():
            group = await client.get_group(group_id) or {}
            members = await client.list_members(group_id)
            transactions = await client.list_transactions(group_id)
            debts = await client.list_debts(group_id)
            groups.append(
                {
                    "id": group_id,
                    "name": group.get("name"),
                    "currency": group.get("convertedToCurrency"),
                    "me": link.get("member") if isinstance(link, dict) else None,
                    "members": [
                        {
                            "id": i,
                            "name": m.get("name"),
                            "active": bool(m.get("active", True)),
                            "weight": str(m.get("defaultWeight", "1")),
                        }
                        for i, m in members.items()
                        if isinstance(m, dict)
                    ],
                    "transactions": [t | {"id": i} for i, t in transactions.items() if isinstance(t, dict)],
                    "debts": debts,
                }
            )
            print(f"read {len(groups)}: {len(transactions)} transactions", file=sys.stderr)
    finally:
        await client.aclose()
    json.dump({"groups": groups}, sys.stdout)


asyncio.run(main())
