import {Miniflare,convertV4MiniflareOptions} from "miniflare";
import {readFileSync,mkdtempSync,rmSync} from "node:fs";
import assert from "node:assert/strict";
const dir=mkdtempSync(".wrangler/mf-smoke-");
const token="fake-local-smoke-token-123456789000";
const opts=convertV4MiniflareOptions({modules:true,scriptPath:".wrangler/smoke-worker.mjs",compatibilityDate:"2026-12-01",d1Databases:{DB:"smoke-star-talk"},d1Persist:dir,bindings:{AGENT_TOKEN:token,RSS_FEEDS:"",SCHEDULE_ENABLED:"true"},host:"127.0.0.1",port:0});
opts.resourcePersistencePath=process.cwd()+"/"+dir;
let mf=new Miniflare(opts);
const req=(path,method="GET",body)=>mf.dispatchFetch("https://example.org"+path,{method,headers:{Authorization:"Bearer "+token,"content-type":"application/json"},body:body===undefined?undefined:JSON.stringify(body)});
try{
 const db=await mf.getD1Database("DB");
 for(const statement of readFileSync("migrations/0001_init.sql","utf8").split(";").map(x=>x.trim()).filter(Boolean))await db.prepare(statement).run();
 assert.equal((await mf.dispatchFetch("https://example.org/api/v1/status")).status,401);
 assert.equal((await req("/api/v1/status")).status,200);
 const task=await (await req("/api/v1/tasks","POST",{title:"本地模拟",query:"",zone:"Asia/Shanghai",localTime:"09:00",enabled:true})).json();
 await db.prepare("UPDATE tasks SET next_run=1 WHERE id=?").bind(task.id).run();
 await req("/__local_test_tick");await req("/__local_test_tick");
 const inbox=await (await req("/api/v1/inbox")).json();assert.equal(inbox.length,1);assert.equal(inbox[0].status,"no_results");
 await mf.dispose();mf=new Miniflare(opts);
 assert.equal((await (await req("/api/v1/tasks")).json())[0].id,task.id);
 assert.equal((await (await req("/api/v1/inbox")).json()).length,1);
 console.log("PASS: real workerd+D1, HTTP auth, scheduled handler core, dedup, restart persistence");
}finally{await mf.dispose();rmSync(dir,{recursive:true,force:true})}
