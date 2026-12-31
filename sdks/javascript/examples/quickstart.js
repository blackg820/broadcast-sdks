import { BroadcastClient } from "../src/index.js";
const client = new BroadcastClient({ apiKey: process.env.BROADCAST_API_KEY || "bc_live_replace_me" });
console.log(await client.health());
