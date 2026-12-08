import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;

const allowedOrigins = new Set([
  "https://appassets.androidplatform.net",
  ...(Deno.env.get("VIVAH_TEST_ORIGINS")||"").split(",").filter(Boolean),
  "https://upiauto113.vercel.app",
  "https://vivahkhara.vercel.app",
  "https://shaadi-kharch-diary-v2.vercel.app",
  "https://shaadi-kharch-diary-three.vercel.app",
  "capacitor://localhost",
  "http://localhost",
  "http://localhost:3000",
  "https://localhost"
]);

function headers(origin: string | null) {
  const allow = origin && allowedOrigins.has(origin) ? origin : "null";
  return {
    "Access-Control-Allow-Origin": allow,
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
    "Content-Type": "application/json"
  };
}

function reply(origin: string | null, body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: headers(origin) });
}

function normalizePhone(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  const value = raw.trim().replace(/[०-९]/g, c => String(c.charCodeAt(0) - 0x966)).replace(/[ ()-]/g, "");
  if (/^[6-9][0-9]{9}$/.test(value)) return "+91" + value;
  if (/^91[6-9][0-9]{9}$/.test(value)) return "+" + value;
  if (/^\+[1-9][0-9]{7,14}$/.test(value)) return value;
  return null;
}

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("origin");
  if (req.method === "OPTIONS") return new Response("ok", { headers: headers(origin) });
  if (req.method !== "POST") return reply(origin, { code: "method_not_allowed" }, 405);
  if (!origin || !allowedOrigins.has(origin)) return reply(origin, { code: "origin_not_allowed" }, 403);

  try {
    const body = await req.json();
    const phone = normalizePhone(body?.phone);
    const email = typeof body?.email==="string" ? body.email.trim().toLowerCase() : "";
    const password = body?.password;
    if ((!phone && (!email || email.length>254 || !/^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$/.test(email))) ||
        (phone && email) || typeof password !== "string" || password.length < 1 || password.length > 128) {
      return reply(origin, { code: "invalid_credentials" }, 400);
    }
    const admin = createClient(supabaseUrl, serviceRoleKey, {auth:{persistSession:false,autoRefreshToken:false}});
    let accountEmail=email;
    if(phone){
      const {data:mapping,error}=await admin.from("vivah_mobile_login_map").select("email").eq("phone",phone).maybeSingle();
      if(error)return reply(origin,{code:"temporarily_unavailable"},503);
      accountEmail=mapping?.email || "number-"+phone.slice(1)+"@mobile.shaadi-kharch-diary-three.vercel.app";
    }
    const authResponse = await fetch(supabaseUrl + "/auth/v1/token?grant_type=password", {
      method:"POST",headers:{apikey:anonKey,"Content-Type":"application/json"},body:JSON.stringify({email:accountEmail,password})
    });
    const record=(who:string|null,ok:boolean)=>admin.rpc("vk_record_login",{who,channel_name:phone?"mobile":"email",ok});
    if(!authResponse.ok){
      const code=authResponse.status;
      if(code===429)return reply(origin,{code:"over_request_rate_limit"},429);
      if(code>=500)return reply(origin,{code:"temporarily_unavailable"},503);
      await record(null,false);
      return reply(origin,{code:"invalid_credentials"},401);
    }
    const session = await authResponse.json();
    await record(session.user.id,true);
    return reply(origin, session, 200);
  } catch {
    return reply(origin, { code: "temporarily_unavailable" }, 503);
  }
});
