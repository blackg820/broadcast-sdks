package broadcast

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
)

func TestGoSDK_Conformance(t *testing.T) {
	var post500Count int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/health" {
			_ = json.NewEncoder(w).Encode(map[string]any{"status": "ok"})
			return
		}
		if r.URL.Path == "/api/types" {
			_ = json.NewEncoder(w).Encode(map[string]any{"types": []any{map[string]any{"type": "copymessage"}}})
			return
		}
		if r.URL.Path == "/api/languages" {
			_ = json.NewEncoder(w).Encode(map[string]any{"languages": []any{map[string]any{"code": "en"}}})
			return
		}
		if r.URL.Path == "/redirect-test" {
			http.Redirect(w, r, "https://evil.example/steal", http.StatusFound)
			return
		}
		tenant := ""
		switch r.Header.Get("X-API-Key") {
		case "bc_live_test_key":
			tenant = "tenant_demo"
		case "bc_live_test_key_tenant_b":
			tenant = "tenant_beta"
		default:
			w.WriteHeader(401)
			_ = json.NewEncoder(w).Encode(map[string]any{"message": "Invalid API credential"})
			return
		}
		switch r.URL.Path {
		case "/api/bots":
			_ = json.NewEncoder(w).Encode(map[string]any{"status": 200, "bots": []any{map[string]any{"tenant_id": tenant}}})
		case "/api/status/123456789":
			_ = json.NewEncoder(w).Encode(map[string]any{"bot_id": "123456789", "tenant_id": tenant, "running": false})
		case "/api/status/403bot":
			w.WriteHeader(403)
			_ = json.NewEncoder(w).Encode(map[string]any{"message": "Bot owned by another tenant"})
		case "/api/status/429bot":
			w.Header().Set("Retry-After", "1")
			w.WriteHeader(429)
			_ = json.NewEncoder(w).Encode(map[string]any{"message": "Rate limit exceeded"})
		case "/api/status/malformed":
			_, _ = w.Write([]byte("{bad-json"))
		case "/api/broadcast":
			var b map[string]any
			_ = json.NewDecoder(r.Body).Decode(&b)
			if b["type"] == "trigger_500" {
				atomic.AddInt32(&post500Count, 1)
				w.WriteHeader(500)
				_ = json.NewEncoder(w).Encode(map[string]any{"message": "Server error"})
				return
			}
			_ = json.NewEncoder(w).Encode(map[string]any{"status": 200, "campaign_id": "cmp_new"})
		case "/api/stop":
			_ = json.NewEncoder(w).Encode(map[string]any{"status": 200})
		case "/api/campaigns":
			_ = json.NewEncoder(w).Encode(map[string]any{"status": 200, "campaigns": []any{}})
		case "/api/campaigns/cmp_1":
			_ = json.NewEncoder(w).Encode(map[string]any{"status": 200, "campaign": map[string]any{"campaign_id": "cmp_1"}})
		case "/api/integrations/cleanup":
			_ = json.NewEncoder(w).Encode(map[string]any{"status": 200, "enabled": true})
		default:
			w.WriteHeader(404)
		}
	}))
	defer srv.Close()

	if _, err := NewClient(Config{APIKey: "bc_live_test_key", BaseURL: "http://remote.example"}); err == nil {
		t.Fatal("expected HTTPS enforcement error")
	}
	if _, err := NewClient(Config{APIKey: "", BaseURL: srv.URL}); err == nil {
		t.Fatal("expected empty API key error")
	}

	cA, err := NewClient(Config{APIKey: "bc_live_test_key", BaseURL: srv.URL, MaxGetRetries: 1})
	if err != nil { t.Fatal(err) }
	cB, err := NewClient(Config{APIKey: "bc_live_test_key_tenant_b", BaseURL: srv.URL, MaxGetRetries: 1})
	if err != nil { t.Fatal(err) }

	if strings.Contains(cA.String(), "bc_live_test_key") {
		t.Fatal("API key leaked in String()")
	}

	ctx := context.Background()
	if _, err := cA.Health(ctx); err != nil { t.Fatal(err) }
	if _, err := cA.GetTypes(ctx); err != nil { t.Fatal(err) }
	if _, err := cA.GetLanguages(ctx); err != nil { t.Fatal(err) }

	botsA, err := cA.ListBots(ctx)
	if err != nil { t.Fatal(err) }
	botsB, err := cB.ListBots(ctx)
	if err != nil { t.Fatal(err) }
	if botsA["bots"].([]any)[0].(map[string]any)["tenant_id"] != "tenant_demo" ||
		botsB["bots"].([]any)[0].(map[string]any)["tenant_id"] != "tenant_beta" {
		t.Fatal("multi-tenant isolation failed")
	}

	if _, err := cA.SendBroadcast(ctx, map[string]any{"token": "123:t", "type": "copymessage"}); err != nil { t.Fatal(err) }
	if _, err := cA.GetStatus(ctx, "123456789", "en"); err != nil { t.Fatal(err) }
	if _, err := cA.StopBroadcast(ctx, "123456789"); err != nil { t.Fatal(err) }
	if _, err := cA.ListCampaigns(ctx); err != nil { t.Fatal(err) }
	if _, err := cA.GetCampaign(ctx, "cmp_1"); err != nil { t.Fatal(err) }
	if _, err := cA.ConfigureCleanup(ctx, true, "https://cb.example", "sec"); err != nil { t.Fatal(err) }

	var dummy map[string]any
	if err := cA.Do(ctx, "GET", "/redirect-test", nil, true, &dummy); err == nil {
		t.Fatal("expected redirect to be blocked")
	}
	if _, err := cA.GetStatus(ctx, "403bot", "en"); err == nil {
		t.Fatal("expected 403 error")
	}
	if _, err := cA.GetStatus(ctx, "429bot", "en"); err == nil {
		t.Fatal("expected 429 error")
	}
	if _, err := cA.GetStatus(ctx, "malformed", "en"); err == nil {
		t.Fatal("expected malformed JSON error")
	}
	if _, err := cA.SendBroadcast(ctx, map[string]any{"token": "123:t", "type": "trigger_500"}); err == nil {
		t.Fatal("expected 500 error")
	}
	if atomic.LoadInt32(&post500Count) != 1 {
		t.Fatalf("POST /api/broadcast was retried! count=%d", post500Count)
	}
	if !VerifyWebhookSecret("whsec_abc", "whsec_abc") || VerifyWebhookSecret("whsec_abc", "whsec_bad") {
		t.Fatal("webhook verification failed")
	}
}
