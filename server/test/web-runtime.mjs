import {Miniflare,convertV4MiniflareOptions} from "miniflare";
import assert from "node:assert/strict";
const token="fake-local-test-token-never-deploy-1234567";
let calls=0;
const outbound=async req=>{
 calls++;
 console.log("mock_outbound",req.method,new URL(req.url).pathname);
 assert.equal(req.headers.get("Authorization"),"Bearer tvly-test-only");
 const body=await req.json();
 if(new URL(req.url).pathname==="/search"){assert.equal(body.search_depth,"basic");return Response.json({results:[{title:"Mock news",url:"https://news.example.org/story",content:"mock evidence"}]})}
 if(new URL(req.url).pathname==="/extract")return Response.json({results:[{url:body.urls[0],raw_content:"mock page"}]});
 return new Response("error",{status:404});
};
const opts=convertV4MiniflareOptions({modules:true,scriptPath:".dry-run/worker.js",compatibilityDate:"2026-12-01",compatibilityFlags:["fetch_redirect_error"],d1Databases:{DB:"local-web"},bindings:{AGENT_TOKEN:token,TAVILY_API_KEY:"tvly-test-only"},outboundService:outbound,host:"127.0.0.1",port:0});
const mf=new Miniflare(opts);
try{
 for (const [path,body] of [["web-search",{query:"news"}],["web-fetch",{url:"https://news.example.org/story"}]]){
  let r=await mf.dispatchFetch("https://example.org/api/v1/tools/"+path,{method:"POST",headers:{Authorization:"Bearer "+token,"Content-Type":"application/json"},body:JSON.stringify(body)});
  const data=await r.json();
  console.log(path,r.status,data);
  assert.equal(r.status,200);
 }
 assert.equal(calls,2);
} finally {await mf.dispose()}
