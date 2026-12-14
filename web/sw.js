self.addEventListener("install",event=>event.waitUntil(self.skipWaiting()));
const CACHE="quiz-loop-static-9.1";
const staticPath=/^\/(?:$|index\.html$|[\w-]+\.(?:css|js|png|webmanifest)$|vendor\/[\w./-]+$)/;
self.addEventListener("activate",event=>event.waitUntil((async()=>{
  for(const key of await caches.keys())if(key.startsWith("quiz-loop-static-")&&key!==CACHE)await caches.delete(key);
  await self.clients.claim();
})()));
self.addEventListener("fetch",event=>{
  const req=event.request,url=new URL(req.url);
  if(req.method!=="GET"||url.origin!==location.origin||!staticPath.test(url.pathname)||req.headers.has("authorization"))return;
  event.respondWith((async()=>{
    const cache=await caches.open(CACHE);
    if(url.pathname==="/config.js"){
      try{const res=await fetch(req,{cache:"no-store"});if(res.ok)await cache.put(req,res.clone());return res;}
      catch(err){const saved=await cache.match(req);if(saved)return saved;throw err;}
    }
    const hit=await cache.match(req);if(hit)return hit;
    const res=await fetch(req);if(res.ok && res.type==="basic")await cache.put(req,res.clone());return res;
  })());
});
self.addEventListener("push",event=>event.waitUntil(self.registration.showNotification("Quiz Loop",{body:event.data?.text()||"Time for a short review?",tag:"study-reminder"})));
self.addEventListener("notificationclick",event=>{event.notification.close();event.waitUntil((async()=>{
  const url=new URL("/#Dashboard?rescue=1",location.origin);
  for(const client of await self.clients.matchAll({type:"window"})){
    if(new URL(client.url).origin===location.origin){await client.focus();client.postMessage("rescue");return;}
  }
  await self.clients.openWindow(url.href);
})());});
