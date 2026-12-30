import app,{tick} from "../src/worker.ts";
export default {async fetch(req:Request,env:any){if(new URL(req.url).pathname==="/__local_test_tick"){await app.scheduled({},env,{});return new Response("ok")}return app.fetch(req,env)}};
