// =====================================================================
// SuperLibrary — "payments" Edge Function
//
// Deploy (no CLI needed):
//   Supabase Dashboard -> Edge Functions -> Deploy a new function
//   -> "Via Editor" -> name it exactly:  payments
//   -> paste this whole file -> Deploy.
//
// Secrets (Dashboard -> Edge Functions -> Secrets), for YOUR SuperLibrary
// Razorpay account — used only for owners buying a SuperLibrary plan:
//   RAZORPAY_KEY_ID      rzp_live_xxxxxxxxxxxx   (or rzp_test_... while testing)
//   RAZORPAY_KEY_SECRET  xxxxxxxxxxxxxxxxxxxxxx
//
// Library fees (students buying a seat) go to each OWNER's own Razorpay
// account: the owner saves their Key ID + Key Secret in the app
// (Master -> Payment Settings). The secret is stored in a table no app
// user can read; only this function can.
//
// Actions (POST JSON body, signed-in user's JWT in Authorization):
//   { action: "subscription_order", library_id, plan, cycle }
//   { action: "subscription_verify", order_id, payment_id, signature }
//   { action: "seat_order", member_id, shifts: [..], months, seat_no? }
//   { action: "seat_verify", order_id, payment_id, signature }
// =====================================================================
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

// Keep in step with SubPlan / BillingCycle in lib/models/models.dart
const PLAN_PRICE: Record<string, number> = {
  starter: 299,
  professional: 599,
  business: 1199,
};
const CYCLES: Record<string, { months: number; discount: number }> = {
  monthly: { months: 1, discount: 0 },
  quarterly: { months: 3, discount: 0.05 },
  halfyearly: { months: 6, discount: 0.1 },
  yearly: { months: 12, discount: 0.15 },
  "2year": { months: 24, discount: 0.2 },
  "5year": { months: 60, discount: 0.3 },
};
const SEAT_MONTHS = [1, 2, 3, 6, 12];

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
const fail = (message: string, status = 400) =>
  json({ ok: false, message }, status);

async function hmacHex(secret: string, data: string) {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey(
    "raw",
    enc.encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", key, enc.encode(data));
  return [...new Uint8Array(sig)]
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

function safeEqual(a: string, b: string) {
  if (a.length !== b.length) return false;
  let r = 0;
  for (let i = 0; i < a.length; i++) r |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return r === 0;
}

async function razorpayOrder(
  keyId: string,
  secret: string,
  paise: number,
  receipt: string,
  notes: Record<string, string>,
) {
  const res = await fetch("https://api.razorpay.com/v1/orders", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: "Basic " + btoa(`${keyId}:${secret}`),
    },
    body: JSON.stringify({
      amount: paise,
      currency: "INR",
      receipt: receipt.slice(0, 40),
      notes,
      payment_capture: 1,
    }),
  });
  const body = await res.json();
  if (!res.ok) {
    throw new Error(
      body?.error?.description ?? `Razorpay error ${res.status}`,
    );
  }
  return body as { id: string; amount: number; currency: string };
}

async function razorpayPayment(keyId: string, secret: string, id: string) {
  const res = await fetch(`https://api.razorpay.com/v1/payments/${id}`, {
    headers: { Authorization: "Basic " + btoa(`${keyId}:${secret}`) },
  });
  if (!res.ok) return null;
  return (await res.json()) as {
    status: string;
    amount: number;
    order_id: string;
  };
}

function addMonths(from: Date, months: number) {
  const d = new Date(from);
  d.setMonth(d.getMonth() + months);
  return d;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return fail("POST only", 405);

  try {
    const url = Deno.env.get("SUPABASE_URL")!;
    const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const auth = req.headers.get("Authorization") ?? "";

    const userClient = createClient(url, anon, {
      global: { headers: { Authorization: auth } },
    });
    const { data: u } = await userClient.auth.getUser();
    const user = u?.user;
    if (!user) return fail("Please sign in again.", 401);

    const db = createClient(url, service);
    const body = await req.json().catch(() => ({}));
    const action = String(body.action ?? "");

    // ---------------------------------------------------------------
    // Owner buys a SuperLibrary plan (money goes to SuperLibrary)
    // ---------------------------------------------------------------
    if (action === "subscription_order" || action === "subscription_verify") {
      const keyId = Deno.env.get("RAZORPAY_KEY_ID") ?? "";
      const secret = Deno.env.get("RAZORPAY_KEY_SECRET") ?? "";
      if (!keyId || !secret) {
        return fail(
          "Online payment is not set up yet (RAZORPAY_KEY_ID / RAZORPAY_KEY_SECRET missing on the server).",
          503,
        );
      }

      if (action === "subscription_order") {
        const plan = String(body.plan ?? "");
        const cycle = CYCLES[String(body.cycle ?? "")];
        const price = PLAN_PRICE[plan];
        if (!price || !cycle) return fail("Unknown plan or billing cycle.");

        const { data: lib } = await db
          .from("libraries")
          .select("id, name, owner_id")
          .eq("id", String(body.library_id ?? ""))
          .maybeSingle();
        if (!lib || lib.owner_id !== user.id) {
          return fail("Only the library owner can buy a plan.", 403);
        }

        const rupees = price * cycle.months * (1 - cycle.discount);
        const paise = Math.round(rupees * 100);
        const order = await razorpayOrder(
          keyId,
          secret,
          paise,
          `sub_${lib.id.slice(0, 8)}_${Date.now()}`,
          { library_id: lib.id, plan, cycle: String(body.cycle) },
        );
        await db.from("subscription_payments").insert({
          library_id: lib.id,
          plan,
          cycle: String(body.cycle),
          months: cycle.months,
          amount: paise / 100,
          rzp_order_id: order.id,
        });
        return json({
          ok: true,
          key_id: keyId,
          order_id: order.id,
          amount: paise / 100,
          name: "SuperLibrary",
        });
      }

      // subscription_verify
      const orderId = String(body.order_id ?? "");
      const paymentId = String(body.payment_id ?? "");
      const signature = String(body.signature ?? "");
      const { data: sp } = await db
        .from("subscription_payments")
        .select("*")
        .eq("rzp_order_id", orderId)
        .maybeSingle();
      if (!sp) return fail("Order not found.", 404);

      const { data: lib } = await db
        .from("libraries")
        .select("id, owner_id, plan, plan_expires_at, total_seats")
        .eq("id", sp.library_id)
        .maybeSingle();
      if (!lib || lib.owner_id !== user.id) return fail("Not your library.", 403);
      if (sp.status === "paid") {
        return json({ ok: true, plan: lib.plan, plan_expires_at: lib.plan_expires_at });
      }

      const expected = await hmacHex(secret, `${orderId}|${paymentId}`);
      if (!safeEqual(expected, signature)) {
        await db.from("subscription_payments").update({ status: "failed" }).eq("id", sp.id);
        return fail("Payment could not be verified. You have not been charged for a plan.");
      }
      const pay = await razorpayPayment(keyId, secret, paymentId);
      if (
        pay &&
        (pay.order_id !== orderId ||
          !["captured", "authorized"].includes(pay.status))
      ) {
        return fail("Payment is not complete yet. Please try again in a minute.");
      }

      // Renewing the same paid plan early stacks on top of the old expiry.
      const now = new Date();
      const old = lib.plan_expires_at ? new Date(lib.plan_expires_at) : null;
      const base =
        lib.plan === sp.plan && old && old > now ? old : now;
      const expires = addMonths(base, sp.months);
      const seatLimit =
        sp.plan === "professional" ? 150 :
        sp.plan === "business" ? -1 : 50;
      const totalSeats =
        seatLimit === -1
          ? Number(lib.total_seats ?? 0)
          : Math.min(Number(lib.total_seats ?? 0), seatLimit);

      const { error } = await db
        .from("libraries")
        .update({
          plan: sp.plan,
          plan_expires_at: expires.toISOString(),
          total_seats: totalSeats,
        })
        .eq("id", lib.id);
      if (error) return fail(error.message, 500);
      await db
        .from("subscription_payments")
        .update({
          status: "paid",
          rzp_payment_id: paymentId,
          paid_at: now.toISOString(),
        })
        .eq("id", sp.id);
      return json({ ok: true, plan: sp.plan, plan_expires_at: expires.toISOString() });
    }

    // ---------------------------------------------------------------
    // Student buys / renews a seat (money goes to the library owner)
    // ---------------------------------------------------------------
    if (action === "seat_order") {
      const { data: m } = await db
        .from("members")
        .select("id, name, phone, library_id, auth_user_id")
        .eq("id", String(body.member_id ?? ""))
        .maybeSingle();
      if (!m || m.auth_user_id !== user.id) return fail("Not your membership.", 403);

      const months = Number(body.months ?? 1);
      if (!SEAT_MONTHS.includes(months)) return fail("Choose 1, 2, 3, 6 or 12 months.");
      const wanted: string[] = Array.isArray(body.shifts)
        ? [...new Set((body.shifts as unknown[]).map((s) => String(s)))]
        : [];
      if (!wanted.length) return fail("Pick at least one plan.");

      const [{ data: lib }, { data: sec }, { data: shifts }] = await Promise.all([
        db.from("libraries").select("id, name, total_seats, plan, razorpay_key_id").eq("id", m.library_id).maybeSingle(),
        db.from("library_payment_secrets").select("key_secret").eq("library_id", m.library_id).maybeSingle(),
        db.from("shifts").select("name, fee").eq("library_id", m.library_id),
      ]);
      const keyId = String(lib?.razorpay_key_id ?? "");
      if (!lib || !keyId.startsWith("rzp_") || !sec?.key_secret) {
        return fail("This library does not take online payments yet. Please pay at the desk.");
      }

      const feeOf = new Map((shifts ?? []).map((s) => [String(s.name), Number(s.fee)]));
      if (wanted.some((n) => !feeOf.has(n))) return fail("One of those plans no longer exists.");
      const perMonth = wanted.reduce((s, n) => s + (feeOf.get(n) ?? 0), 0);
      const rupees = perMonth * months;
      if (rupees < 1) return fail("This plan has no fee set. Please ask the library.");

      let seatNo: number | null = null;
      if (body.seat_no !== undefined && body.seat_no !== null && body.seat_no !== "") {
        seatNo = Number(body.seat_no);
        const plan = String(lib.plan ?? "trial");
        const seatLimit =
          plan === "professional" ? 150 :
          plan === "business" ? -1 : 50;
        const effectiveSeats =
          seatLimit === -1
            ? Number(lib.total_seats ?? 0)
            : Math.min(Number(lib.total_seats ?? 0), seatLimit);
        if (!Number.isInteger(seatNo) || seatNo < 1 || seatNo > effectiveSeats) {
          return fail("That seat number does not exist.");
        }
        const { data: holder } = await db.rpc("sl_seat_holder", {
          p_library: lib.id,
          p_seat: seatNo,
          p_shifts: wanted.includes("Full Day") ? ["Full Day"] : wanted,
          p_except_member: m.id,
        });
        if (holder) return fail(`Seat ${seatNo} was just taken. Please pick another.`);
      }

      const paise = Math.round(rupees * 100);
      const order = await razorpayOrder(
        keyId,
        sec.key_secret,
        paise,
        `seat_${m.id.slice(0, 8)}_${Date.now()}`,
        { member_id: m.id, seat: String(seatNo ?? ""), plans: wanted.join(" + ") },
      );
      await db.from("seat_orders").insert({
        library_id: lib.id,
        member_id: m.id,
        member_name: m.name,
        seat_no: seatNo,
        shifts: wanted,
        months,
        amount: paise / 100,
        rzp_order_id: order.id,
      });
      return json({
        ok: true,
        key_id: keyId,
        order_id: order.id,
        amount: paise / 100,
        name: lib.name,
      });
    }

    if (action === "seat_verify") {
      const orderId = String(body.order_id ?? "");
      const paymentId = String(body.payment_id ?? "");
      const signature = String(body.signature ?? "");
      const { data: so } = await db
        .from("seat_orders")
        .select("id, library_id, member_id, status")
        .eq("rzp_order_id", orderId)
        .maybeSingle();
      if (!so) return fail("Order not found.", 404);
      const { data: m } = await db
        .from("members")
        .select("auth_user_id")
        .eq("id", so.member_id)
        .maybeSingle();
      if (!m || m.auth_user_id !== user.id) return fail("Not your order.", 403);

      const [{ data: lib }, { data: sec }] = await Promise.all([
        db.from("libraries").select("razorpay_key_id").eq("id", so.library_id).maybeSingle(),
        db.from("library_payment_secrets").select("key_secret").eq("library_id", so.library_id).maybeSingle(),
      ]);
      if (!sec?.key_secret) return fail("Library payment settings changed. Please contact the library.");

      const expected = await hmacHex(sec.key_secret, `${orderId}|${paymentId}`);
      if (!safeEqual(expected, signature)) {
        await db.from("seat_orders").update({ status: "failed" }).eq("id", so.id).eq("status", "created");
        return fail("Payment could not be verified. If money was deducted, show this screen at the library.");
      }
      const pay = await razorpayPayment(String(lib?.razorpay_key_id ?? ""), sec.key_secret, paymentId);
      if (
        pay &&
        (pay.order_id !== orderId ||
          !["captured", "authorized"].includes(pay.status))
      ) {
        return fail("Payment is not complete yet. Please try again in a minute.");
      }

      const { data, error } = await db.rpc("sl_complete_seat_order", {
        p_order_id: orderId,
        p_payment_id: paymentId,
      });
      if (error) return fail(error.message, 500);
      return json(data);
    }

    return fail("Unknown action.");
  } catch (e) {
    return fail(e instanceof Error ? e.message : String(e), 500);
  }
});
