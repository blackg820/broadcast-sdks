import os
from broadcast_sdk import BroadcastClient
c = BroadcastClient(api_key=os.getenv("BROADCAST_API_KEY", "bc_live_replace_me"))
print(c.health())
