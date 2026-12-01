// RFC 8291 single-record payload and RFC 8292 VAPID, using native Web Crypto.
const utf8=new TextEncoder();
const encode=bytes=>btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/=/g,"").replace(/\+/g,"-").replace(/\//g,"_");
const decode=value=>Uint8Array.from(atob(value.replace(/-/g,"+").replace(/_/g,"/")),c=>c.charCodeAt(0));
function join(...parts){
  const arrays=parts.map(p=>new Uint8Array(p)),out=new Uint8Array(arrays.reduce((n,p)=>n+p.length,0));
  let at=0;for(const part of arrays){out.set(part,at);at+=part.length;}return out;
}
async function derive(input,salt,info,bits){
  const key=await crypto.subtle.importKey("raw",input,"HKDF",false,["deriveBits"]);
  return crypto.subtle.deriveBits({name:"HKDF",hash:"SHA-256",salt,info},key,bits);
}
export async function payload(receiver,auth,message){
  const curve={name:"ECDH",namedCurve:"P-256"};
  const pair=await crypto.subtle.generateKey(curve,true,["deriveBits"]);
  const local=await crypto.subtle.exportKey("raw",pair.publicKey),remote=decode(receiver);
  const peer=await crypto.subtle.importKey("raw",remote,curve,false,[]);
  const secret=await crypto.subtle.deriveBits({name:"ECDH",public:peer},pair.privateKey,256);
  const input=await derive(secret,decode(auth),join(utf8.encode("WebPush: info\0"),remote,local),256);
  const salt=crypto.getRandomValues(new Uint8Array(16));
  const aes=await derive(input,salt,utf8.encode("Content-Encoding: aes128gcm\0"),128);
  const iv=await derive(input,salt,utf8.encode("Content-Encoding: nonce\0"),96);
  const key=await crypto.subtle.importKey("raw",aes,"AES-GCM",false,["encrypt"]);
  const body=await crypto.subtle.encrypt({name:"AES-GCM",iv},key,join(utf8.encode(message),[2]));
  return join(salt,[0,0,16,0,65],local,body);
}
export async function authorization(endpoint,pub,priv,subject){
  const raw=decode(pub),alg={name:"ECDSA",namedCurve:"P-256"};
  const key=await crypto.subtle.importKey("jwk",{kty:"EC",crv:"P-256",x:encode(raw.slice(1,33)),y:encode(raw.slice(33)),d:priv},alg,false,["sign"]);
  const token=encode(utf8.encode(JSON.stringify({typ:"JWT",alg:"ES256"})))+"."+encode(utf8.encode(JSON.stringify({
    aud:new URL(endpoint).origin,exp:Math.floor(Date.now()/1000)+3600,sub:subject
  })));
  const sig=await crypto.subtle.sign({name:"ECDSA",hash:"SHA-256"},key,utf8.encode(token));
  return "vapid t="+token+"."+encode(sig)+", k="+pub;
}
