import { authorization, payload } from "./push.js";
Deno.serve(async req=>{
  const secret=Deno.env.get("REMINDER_SECRET");
  if(req.method!=="POST" || !secret || req.headers.get("Authorization")!=="Bearer "+secret)return new Response(null,{status:403});
  try{
    const {endpoint,p256dh,auth,message}=await req.json(),url=new URL(endpoint);
    const hosts=/^(?:fcm\.googleapis\.com|[a-z0-9.-]+\.push\.services\.mozilla\.com|[a-z0-9.-]+\.notify\.windows\.com|(?:[a-z0-9-]+\.)*push\.apple\.com)$/;
    if(url.protocol!=="https:" || url.username || url.password || url.port || !hosts.test(url.hostname) || typeof message!=="string" || message.length>240)return new Response(null,{status:400});
    const headers={Authorization:await authorization(endpoint,Deno.env.get("VAPID_PUBLIC_KEY"),Deno.env.get("VAPID_PRIVATE_KEY"),Deno.env.get("VAPID_SUBJECT")),
      TTL:"900","Content-Encoding":"aes128gcm","Content-Type":"application/octet-stream",Urgency:"low"};
    const res=await fetch(endpoint,{method:"POST",redirect:"error",headers,body:await payload(p256dh,auth,message),signal:AbortSignal.timeout(8000)});
    await res.body?.cancel();
    return new Response(null,{status:res.ok?204:[404,410].includes(res.status)?res.status:502});
  }catch{return new Response(null,{status:502});}
});
