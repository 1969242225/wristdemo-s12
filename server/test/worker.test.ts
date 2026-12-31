import test from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {DatabaseSync} from "node:sqlite";
import {nextRun,parseFeed,search,summarize,tick,route,webSearch,webFetch,publicWebURL} from "../src/worker.ts";
const TOKEN="fake-local-test-token-never-deploy-1234567";
function database(){
 const sql=new DatabaseSync(":memory:");sql.exec(readFileSync(new URL("../migrations/0001_init.sql",import.meta.url),"utf8"));
 const api={prepare(query:string){const stmt=sql.prepare(query);let args:any[]=[];return {bind(...params:any[]){args=params;return this},async first(){return stmt.get(...args)??null},async all(){return {results:stmt.all(...args),meta:{changes:0}}},async run(){return {results:[],meta:{changes:Number(stmt.run(...args).changes)}}}}},async batch(stmts:any[]){sql.exec("BEGIN");try{const res=[];for(const stmt of stmts)res.push(await stmt.run());sql.exec("COMMIT");return res}catch(e){sql.exec("ROLLBACK");throw e}}};
 return {sql,api};
}
const XML="<rss><channel><item><title>模拟新闻</title><link>https://example.org/news</link><description>不可信资料</description><pubDate>2026-12-30</pubDate></item></channel></rss>";
const createBody={title:"模拟热点",query:"",localTime:"09:00",zone:"Asia/Shanghai",enabled:true,useModel:false};
function request(path:string,method="GET",body?:unknown,auth=true){return new Request("https://example.org/api/v1"+path,{method,headers:{...(auth?{Authorization:"Bearer "+TOKEN}:{}),"Content-Type":"application/json"},body:body===undefined?undefined:JSON.stringify(body)})}
test("schedule Beijing UTC and invalid prototype names",()=>{assert.equal(nextRun("09:00","Asia/Shanghai",Date.parse("2026-12-30T00:50:00Z")),Date.parse("2026-12-30T01:00:00Z"));assert.equal(nextRun("09:00","Asia/Shanghai",Date.parse("2026-12-30T01:00:00Z")),Date.parse("2026-12-31T01:00:00Z"));assert.throws(()=>nextRun("09:00","toString",Date.now()))});
test("RSS and Atom, no entity expansion",()=>{assert.equal(parseFeed(XML,"新闻").length,1);assert.equal(parseFeed(XML,"无结果").length,0);assert.throws(()=>parseFeed('<!DOCTYPE x [<!ENTITY e SYSTEM "file:///etc/passwd">]><x>&e;</x>',""));assert.equal(parseFeed('<feed><entry><title>Atom</title><link href="https://example.org/a"/><summary>Hello</summary></entry></feed>',"").length,1)});
test("search filters and deduplicates sources",async()=>{let calls=0;const f=async()=>{calls++;return new Response(XML)};const r=await search({DB:database().api,RSS_FEEDS:"https://example.org/feed,https://example.org/feed2"},"",f as typeof fetch);assert.equal(calls,2);assert.equal(r.articles.length,1)});
test("fake Anthropic request shape and result",async()=>{const env={DB:database().api,MODEL_URL:"https://example.org/v1/messages",MODEL_KEY:"test-only",MODEL_NAME:"fake-model"};const r={articles:parseFeed(XML,""),configuredSources:1,failedSources:0};let calls=0;const f=async(u:any,opts:any)=>{calls++;assert.equal(u.pathname,"/v1/messages");assert.equal(opts.headers["x-api-key"],"test-only");assert.equal(JSON.parse(opts.body).model,"fake-model");return new Response(JSON.stringify({content:[{type:"text",text:"模拟摘要"}]}))};assert.equal(await summarize(env,"测试",r,f as typeof fetch),"模拟摘要");assert.equal(calls,1)});
test("API authentication and settings defaults",async()=>{const env={DB:database().api,AGENT_TOKEN:TOKEN};assert.equal((await route(request("/status","GET",undefined,false),env)).status,401);assert.equal((await route(request("/status"),{...env,AGENT_TOKEN:""})).status,503);assert.equal((await route(request("/status"),env)).status,200);const r=await route(request("/tasks","POST",{...createBody,enabled:undefined}),env);assert.equal(r.status,201);assert.equal((await r.json()).enabled,false);assert.equal((await route(request("/tasks","POST",{...createBody,useModel:true}),env)).status,400)});
test("persistent due claim, inbox, read, pause and delete",async()=>{const {sql,api}=database();const env={DB:api,AGENT_TOKEN:TOKEN,RSS_FEEDS:"https://example.org/feed"};const r=await route(request("/tasks","POST",createBody),env);assert.equal(r.status,201);const t=await r.json();const now=Date.now();sql.prepare("UPDATE tasks SET next_run=? WHERE id=?").run(now-1,t.id);let calls=0;const f=async()=>{calls++;return new Response(XML)};assert.equal(await tick(env,now,f as typeof fetch),true);assert.equal(await tick(env,now,f as typeof fetch),false);assert.equal(calls,1);const inbox=await (await route(request("/inbox"),env)).json();assert.equal(inbox.length,1);assert.match(inbox[0].content,/模拟新闻/);assert.equal((await route(request("/inbox/"+inbox[0].id+"/read","POST"),env)).status,204);assert.equal((await (await route(request("/inbox"),env)).json())[0].read,true);const pause=await route(request("/tasks/"+t.id,"PUT",{...createBody,enabled:false}),env);assert.equal((await pause.json()).enabled,false);assert.equal((await route(request("/tasks/"+t.id,"DELETE"),env)).status,204);assert.deepEqual(await (await route(request("/tasks"),env)).json(),[])});
test("model request failure writes source digest once, no retry",async()=>{const {sql,api}=database(),env={DB:api,AGENT_TOKEN:TOKEN,RSS_FEEDS:"https://example.org/feed",MODEL_URL:"https://example.org/v1/messages",MODEL_KEY:"fake",MODEL_NAME:"fake"};const r=await route(request("/tasks","POST",{...createBody,useModel:true}),env);const t=await r.json();const now=Date.now();sql.prepare("UPDATE tasks SET next_run=? WHERE id=?").run(now-1,t.id);let billed=0;const f=async(u:any)=>{if(u.pathname==="/feed")return new Response(XML);billed++;return new Response("fail",{status:503})};await tick(env,now,f as typeof fetch);await tick(env,now,f as typeof fetch);assert.equal(billed,1);const inbox=await (await route(request("/inbox"),env)).json();assert.equal(inbox[0].status,"model_failed");assert.match(inbox[0].content,/模拟新闻/)});
test("expired interrupted execution does not replay",async()=>{const {sql,api}=database(),env={DB:api,AGENT_TOKEN:TOKEN};const r=await route(request("/tasks","POST",createBody),env);const t=await r.json();const now=Date.now();sql.prepare("UPDATE tasks SET run_id='interrupted',lease_until=?,next_run=? WHERE id=?").run(now-1,now+3600000,t.id);assert.equal(await tick(env,now),false);assert.equal((await (await route(request("/tasks"),env)).json())[0].lastStatus,"interrupted")});

test("web tools require agent token and free search key",async()=>{
 const env={DB:database().api,AGENT_TOKEN:TOKEN};
 assert.equal((await route(request("/tools/web-search","POST",{query:"中文新闻"},false),env)).status,401);
 assert.equal((await route(request("/tools/web-search","POST",{query:"中文新闻"}),env)).status,503);
 assert.equal((await (await route(request("/status"),env)).json()).webSearchConfigured,false);
});
test("web search fixed provider, bounded and authenticated",async()=>{
 const env={DB:database().api,AGENT_TOKEN:TOKEN,TAVILY_API_KEY:"fixture-only"};let calls=0;
 const f=async (url:any,opts:any)=>{calls++;assert.equal(url,"https://api.tavily.com/search");assert.equal(opts.headers.Authorization,"Bearer fixture-only");const b=JSON.parse(opts.body);assert.equal(b.search_depth,"basic");assert.equal(b.time_range,"day");assert.equal(b.max_results,5);return Response.json({results:[{title:"测试报道",url:"https://news.example.org/article",content:"摘要".repeat(1000),published_date:"2026-12-31"},{title:"无效",url:"https://127.0.0.1",content:"private"}]})};
 const r=await route(request("/tools/web-search","POST",{query:"新闻",range:"day"}),env,f as typeof fetch);
 assert.equal(r.status,200);const result=await r.json();assert.equal(result.items.length,1);assert.equal(result.items[0].excerpt.length,2000);assert.equal(calls,1);
});
test("web fetch rejects private URLs and allows only fixed external provider",async()=>{
 for(const url of ["http://example.org","https://localhost","https://127.0.0.1","https://10.0.0.1","https://[::1]","https://router.local","https://user:pass@example.org","https://example.org:8080"])assert.throws(()=>publicWebURL(url));
 const env={DB:database().api,AGENT_TOKEN:TOKEN,TAVILY_API_KEY:"fixture-only"};
 const f=async (url:any,opts:any)=>{assert.equal(url,"https://api.tavily.com/extract");assert.deepEqual(JSON.parse(opts.body).urls,["https://news.example.org/article"]);return Response.json({results:[{url:"https://news.example.org/article",raw_content:"正文".repeat(4000)}]})};
 const r=await webFetch(env,"https://news.example.org/article",f as typeof fetch);assert.equal(r.items[0].excerpt.length,8000);
});
test("web provider stops at rate limit without retry",async()=>{
 const env={DB:database().api,AGENT_TOKEN:TOKEN,TAVILY_API_KEY:"fixture-only"};let calls=0;const f=async()=>{calls++;return new Response("rate limit",{status:429})};
 const r=await route(request("/tools/web-search","POST",{query:"新闻"}),env,f as typeof fetch);assert.equal(r.status,429);assert.equal(calls,1);
});

test("oversized web response rejected rather than silently truncated",async()=>{
 const env={DB:database().api,AGENT_TOKEN:TOKEN,TAVILY_API_KEY:"fixture-only"};const f=async()=>Response.json({results:[{title:"long",url:"https://news.example.org/article",content:"x".repeat(2_100_000)}]});
 const r=await route(request("/tools/web-search","POST",{query:"新闻"}),env,f as typeof fetch);assert.equal(r.status,413);assert.match((await r.json()).error,/no content truncated/);
});
