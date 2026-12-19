// No system trust, proxy or DNS changes. All TCP sockets target loopback.
const h2 = require("node:http2"), tls = require("node:tls"), http = require("node:http");
const fs = require("node:fs"), z = require("node:zlib"), assert = require("node:assert/strict");
const {once}=require("node:events");
const [proxy,ctl]=process.argv.slice(2).map(Number);
const host="127.0.0.1";
const pairs={gzip:[z.gzipSync,z.gunzipSync],deflate:[z.deflateSync,z.inflateSync],br:[z.brotliCompressSync,z.brotliDecompressSync]};
const origin=h2.createSecureServer({cert:fs.readFileSync("backend.pem"),key:fs.readFileSync("backend-key.pem")});
const text="a".repeat(300000)+"before";
let next, seen=0;
origin.on("stream",(s,h)=>{
  assert.equal(s.session.socket.alpnProtocol,"h2");
  if(h[":path"]==="/limit"){
    s.respond({":status":200,"content-type":"text/plain","content-encoding":"gzip"});
    s.end(z.gzipSync(Buffer.alloc(1024*1024+1,65)));
    return;
  }
  if(h[":path"]==="/long"){
    s.respond({":status":200,"content-type":"application/x-ndjson","content-encoding":"gzip"});
    s.end(z.gzipSync(Buffer.from(("before"+"r".repeat(60000)+"\n").repeat(24))));
    return;
  }
  if(h[":path"]==="/live"){
    s.respond({":status":200,"content-type":"text/event-stream"});
    next=()=>s.end("data: before2\n\n");
    const b=Buffer.from("data: 测试before1\r\n\r\n");
    s.write(b.subarray(0,7));
    setTimeout(()=>s.write(b.subarray(7)),30);
    return;
  }
  if(h[":path"]==="/upload"){
    let got="";
    s.setEncoding("utf8");
    s.on("data",c=>{got+=c;if(got==="after1\n" && next){const trigger=next;next=null;trigger();}});
    s.on("end",()=>{
      assert.equal(got,"after1\nafter2\n");
      s.respond({":status":200,"content-type":"text/plain"});
      s.end("ok");
    });
    return;
  }
  assert.equal(h["x-tick"],"yes");
  const [zip,unzip]=pairs[h["content-encoding"]];
  const chunks=[];
  s.on("data",b=>chunks.push(b));
  s.on("end",()=>{
    const body=Buffer.concat(chunks);
    assert.equal(+h["content-length"],body.length);
    assert.equal(unzip(body).toString(),text.replace("before","after"));
    seen++;
    s.respond({":status":200,"content-type":"text/plain","content-encoding":h["content-encoding"],etag:"old"});
    s.end(zip(Buffer.from("b".repeat(300000)+"before")));
  });
});
async function api(path,data,code){
  const c=http.request({host,port:ctl,path,method:data?"PUT":"GET",headers:{"Content-Type":"application/json"}});
  const wait=once(c,"response");
  c.end(data?JSON.stringify(data):undefined);
  const [r]=await wait;
  let str="";
  for await(const b of r)str+=b;
  assert.equal(r.statusCode,code);
  return str?JSON.parse(str):null;
}
async function main(){
  origin.listen(0,host);await once(origin,"listening");
  const name="localhost:"+origin.address().port;
  const rules={enabled:true,mitm:{enabled:true,hostnames:[name]},scripts:[]};
  for(const [hook_type,pattern] of [["request-body","/bulk$"],["response-body","/(bulk|limit)$"],["response-stream","/(live|long)$"],["request-stream","/upload$"]]){
    rules.scripts.push({id:hook_type,name:hook_type,hook_type,pattern,script:"js: return body.replace('before','after')"});
  }
  const job={id:"job",name:"job",hook_type:"cron",cron:"* * * * *",pattern:"/bulk$",script:"js: return {'X-Tick':'yes'}"};
  rules.scripts.push(job);
  await api("/rewrite",rules,204);
  for(const bad of [{cron:"*/0 * * * *"},{cron:"0 0 0 * *"},{interval_seconds:1}]){
    await api("/rewrite",{enabled:true,scripts:[{...job,...bad}]},400);
  }
  await new Promise(r=>setTimeout(r,1200));
  const jobs=await api("/rewrite/jobs",null,200);
  assert.equal(jobs.length,1);assert(jobs[0].runs>=1);assert.equal(jobs[0].errors,0);
  console.log("PASS cron scheduled, invalid schedules rejected, previous jobs retained");
  const conn=http.request({host,port:proxy,method:"CONNECT",path:name,headers:{Host:name}});
  const tunnel=once(conn,"connect");conn.end();
  const [res,socket]=await tunnel;
  assert.equal(res.statusCode,200);
  const secure=tls.connect({socket,servername:"localhost",ca:fs.readFileSync("origin-ca.pem"),ALPNProtocols:["h2"]});
  await once(secure,"secureConnect");
  assert.equal(secure.alpnProtocol,"h2");
  const session=h2.connect("https://"+name,{createConnection:()=>secure});
  await Promise.all(Object.entries(pairs).map(async ([encoding,[zip,unzip]])=>{
    const req=session.request({":method":"POST",":path":"/bulk","content-type":"text/plain","content-encoding":encoding});
    const wait=once(req,"response");
    req.end(zip(Buffer.from(text)));
    const [headers]=await wait;
    assert.equal(headers[":status"],200);
    assert.equal(headers.etag,undefined);
    assert.equal(headers["content-encoding"],encoding);
    const chunks=[];for await(const b of req)chunks.push(b);
    const bytes=Buffer.concat(chunks);
    assert.equal(bytes.length,+headers["content-length"]);
    assert.equal(unzip(bytes).toString(),"b".repeat(300000)+"after");
  }));
  assert.equal(seen,3);
  console.log("PASS HTTP/2 both legs, 3 multiplexed streams, gzip deflate br, 300006 decoded bytes per direction");
  const upload=session.request({":method":"POST",":path":"/upload","content-type":"application/x-ndjson"});
  next=()=>upload.end("before2\n");
  upload.write("before1\n");
  let result="";for await(const b of upload)result+=b;
  assert.equal(result,"ok");
  const live=session.request({":path":"/live"});
  live.setEncoding("utf8");result="";
  for await(const b of live){
    result+=b;
    if(result.endsWith("\r\n\r\n") && next){const trigger=next;next=null;trigger();}
  }
  assert.equal(result,"data: 测试after1\r\n\r\ndata: after2\n\n");
  console.log("PASS bidirectional streaming before EOF, UTF-8 split, SSE and CRLF preserved");
  const overflow=session.request({":path":"/limit"});
  let delivered=0;
  let rejected=false;
  try {
    for await(const b of overflow)delivered+=b.length;
  }catch(e){rejected=e.code==="ERR_HTTP2_STREAM_ERROR";}
  assert.equal(delivered,0);
  assert(rejected || overflow.rstCode!==0);
  console.log("PASS 1048577 decoded bytes rejected before output");
  const long=session.request({":path":"/long"});
  const [meta]=await once(long,"response");
  assert.equal(meta["content-encoding"],undefined);
  const lines=[];
  for await (const chunk of long)lines.push(chunk);
  const plain=Buffer.concat(lines);
  assert.equal(plain.toString(),("after"+"r".repeat(60000)+"\n").repeat(24));
  console.log("PASS compressed NDJSON beyond 1 MiB:",plain.length,"bytes");
  session.close();origin.close();
}
const deadline=setTimeout(()=>{console.error("stream deadline exceeded");process.exit(1)},20000);
main().then(()=>{clearTimeout(deadline);process.exit(0)}).catch(e=>{console.error(e.code||e.message.slice(0,160),e.stack.split("\n").filter(s=>s.includes("at ")).slice(-4));process.exit(1)});
