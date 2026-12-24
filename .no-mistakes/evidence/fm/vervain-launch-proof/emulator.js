// Localhost stand-in for the model API only; Claude Code itself is real.
const http=require('http'),fs=require('fs');
http.createServer((q,r)=>{let b='';q.on('data',d=>b+=d);q.on('end',()=>{
 if(!q.url.startsWith('/v1/messages')||q.url.includes('count_tokens')){r.setHeader('content-type','application/json');r.end(q.url.includes('count_tokens')?'{"input_tokens":1}':'{}');return}
 let j={};try{j=JSON.parse(b)}catch{}
 const m={id:'msg_lab',type:'message',role:'assistant',model:j.model||'m',content:[],stop_reason:null,stop_sequence:null,usage:{input_tokens:1,output_tokens:1}};
 const t='LAB EMULATOR: brief received.';
 if(!j.stream){m.content=[{type:'text',text:t}];m.stop_reason='end_turn';r.setHeader('content-type','application/json');r.end(JSON.stringify(m));return}
 r.setHeader('content-type','text/event-stream');const s=(e,d)=>r.write(`event: ${e}\ndata: ${JSON.stringify({type:e,...d})}\n\n`);
 s('message_start',{message:m});s('content_block_start',{index:0,content_block:{type:'text',text:''}});s('content_block_delta',{index:0,delta:{type:'text_delta',text:t}});s('content_block_stop',{index:0});s('message_delta',{delta:{stop_reason:'end_turn',stop_sequence:null},usage:{output_tokens:1}});s('message_stop',{});r.end();
})}).listen(0,'127.0.0.1',function(){fs.writeFileSync(process.argv[2],String(this.address().port))});
