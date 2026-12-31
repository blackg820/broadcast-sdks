import { BroadcastClient } from "../src/index.js";
const c = new BroadcastClient({ apiKey: process.env.BROADCAST_API_KEY });
console.log(await c.bots.list());
