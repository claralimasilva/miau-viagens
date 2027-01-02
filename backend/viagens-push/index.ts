// FCM is only a wake hint. No trip data, ID, participant, or token is returned
// to the caller; the app must fetch its own authorized state after receipt.
import { makeHandler } from "./handler.mjs";

Deno.serve(makeHandler({
  origin: Deno.env.get("SUPABASE_URL") ?? "",
  adminKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
  serviceAccount: Deno.env.get("MIAU_FIREBASE_SERVICE_ACCOUNT") ?? "",
}));
