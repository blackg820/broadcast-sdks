package broadcast

import (
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/rand"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"
)

const SDKUserAgent = "broadcast-sdk-go/3.0.0"

type Config struct {
	APIKey        string
	BaseURL       string
	Timeout       time.Duration
	MaxGetRetries int
	Lang          string
	HTTPClient    *http.Client
}

type ApiError struct {
	StatusCode int
	Message    string
	RetryAfter int
}

func (e *ApiError) Error() string { return fmt.Sprintf("broadcast api error (%d): %s", e.StatusCode, e.Message) }

type Client struct {
	cfg  Config
	http *http.Client
}

func validateBaseURL(raw string) (string, error) {
	cleaned := strings.TrimRight(strings.TrimSpace(raw), "/")
	u, err := url.Parse(cleaned)
	if err != nil || (u.Scheme != "https" && u.Scheme != "http") || u.Hostname() == "" {
		return "", errors.New("base URL must be a valid https:// URL (or http:// for localhost only)")
	}
	if u.User != nil {
		return "", errors.New("base URL must not contain embedded credentials")
	}
	host := strings.ToLower(u.Hostname())
	if u.Scheme == "http" && host != "127.0.0.1" && host != "localhost" && host != "::1" {
		return "", errors.New("HTTPS is required for non-localhost base URL")
	}
	return cleaned, nil
}

func NewClient(cfg Config) (*Client, error) {
	key := strings.TrimSpace(cfg.APIKey)
	if key == "" {
		key = strings.TrimSpace(os.Getenv("BROADCAST_API_KEY"))
	}
	if key == "" {
		return nil, errors.New("API key is required")
	}
	cfg.APIKey = key
	if strings.TrimSpace(cfg.BaseURL) == "" {
		cfg.BaseURL = "https://broadcast.blackt.uk"
	}
	validURL, err := validateBaseURL(cfg.BaseURL)
	if err != nil {
		return nil, err
	}
	cfg.BaseURL = validURL
	if cfg.Timeout <= 0 {
		cfg.Timeout = 30 * time.Second
	}
	hc := cfg.HTTPClient
	if hc == nil {
		hc = &http.Client{
			Timeout: cfg.Timeout,
			CheckRedirect: func(req *http.Request, via []*http.Request) error {
				return http.ErrUseLastResponse
			},
		}
	}
	return &Client{cfg: cfg, http: hc}, nil
}

func (c *Client) String() string {
	return fmt.Sprintf("BroadcastClient{BaseURL:%q, APIKey:[REDACTED]}", c.cfg.BaseURL)
}

func (c *Client) Do(ctx context.Context, method, path string, body any, auth bool, out any) error {
	method = strings.ToUpper(method)
	// Non-idempotent methods (POST/PUT/PATCH/DELETE) are NEVER auto-retried.
	canRetry := method == http.MethodGet
	attempts := 1
	if canRetry && c.cfg.MaxGetRetries > 0 {
		attempts += c.cfg.MaxGetRetries
	}
	var payload []byte
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			return err
		}
		payload = b
	}
	for i := 0; i < attempts; i++ {
		var reader io.Reader
		if payload != nil {
			reader = bytes.NewReader(payload)
		}
		req, err := http.NewRequestWithContext(ctx, method, c.cfg.BaseURL+path, reader)
		if err != nil {
			return err
		}
		req.Header.Set("Accept", "application/json")
		req.Header.Set("User-Agent", SDKUserAgent)
		if c.cfg.Lang != "" {
			req.Header.Set("X-Lang", c.cfg.Lang)
		}
		if auth {
			req.Header.Set("X-API-Key", c.cfg.APIKey)
		}
		if payload != nil {
			req.Header.Set("Content-Type", "application/json")
		}
		resp, err := c.http.Do(req)
		if err != nil {
			if canRetry && i+1 < attempts {
				select {
				case <-ctx.Done():
					return ctx.Err()
				case <-time.After(time.Duration(200*(1<<i)+rand.Intn(80)) * time.Millisecond):
				}
				continue
			}
			return err
		}
		raw, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		if resp.StatusCode >= 300 && resp.StatusCode < 400 {
			return &ApiError{StatusCode: resp.StatusCode, Message: fmt.Sprintf("Unexpected redirect HTTP %d; redirects are disabled", resp.StatusCode)}
		}
		if resp.StatusCode >= 200 && resp.StatusCode < 300 {
			if out != nil && len(bytes.TrimSpace(raw)) > 0 {
				if err := json.Unmarshal(raw, out); err != nil {
					return &ApiError{StatusCode: resp.StatusCode, Message: "Malformed JSON response from server"}
				}
			}
			return nil
		}
		ra, _ := strconv.Atoi(resp.Header.Get("Retry-After"))
		if canRetry && (resp.StatusCode == 429 || resp.StatusCode >= 500) && i+1 < attempts {
			d := time.Duration(200*(1<<i)+rand.Intn(80)) * time.Millisecond
			if ra > 0 && ra <= 5 {
				d = time.Duration(ra) * time.Second
			}
			select {
			case <-ctx.Done():
				return ctx.Err()
			case <-time.After(d):
			}
			continue
		}
		var errBody map[string]any
		_ = json.Unmarshal(raw, &errBody)
		msg, _ := errBody["message"].(string)
		if msg == "" {
			msg = fmt.Sprintf("HTTP %d", resp.StatusCode)
		}
		return &ApiError{StatusCode: resp.StatusCode, Message: msg, RetryAfter: ra}
	}
	return errors.New("request failed")
}

func (c *Client) Health(ctx context.Context) (map[string]any, error) {
	var out map[string]any
	err := c.Do(ctx, "GET", "/health", nil, false, &out)
	return out, err
}
func (c *Client) GetTypes(ctx context.Context) (map[string]any, error) {
	var out map[string]any
	err := c.Do(ctx, "GET", "/api/types", nil, false, &out)
	return out, err
}
func (c *Client) GetLanguages(ctx context.Context) (map[string]any, error) {
	var out map[string]any
	err := c.Do(ctx, "GET", "/api/languages", nil, false, &out)
	return out, err
}
func (c *Client) SendBroadcast(ctx context.Context, payload map[string]any) (map[string]any, error) {
	p := make(map[string]any, len(payload)+1)
	for k, v := range payload {
		p[k] = v
	}
	if _, ok := p["process"]; !ok {
		p["process"] = "run"
	}
	var out map[string]any
	err := c.Do(ctx, "POST", "/api/broadcast", p, true, &out)
	return out, err
}
func (c *Client) ListBots(ctx context.Context) (map[string]any, error) {
	var out map[string]any
	err := c.Do(ctx, "GET", "/api/bots", nil, true, &out)
	return out, err
}
func (c *Client) GetStatus(ctx context.Context, botID, lang string) (map[string]any, error) {
	if lang == "" {
		lang = "en"
	}
	var out map[string]any
	err := c.Do(ctx, "GET", "/api/status/"+url.PathEscape(botID)+"?lang="+url.QueryEscape(lang), nil, true, &out)
	return out, err
}
func (c *Client) StopBroadcast(ctx context.Context, botID string) (map[string]any, error) {
	var out map[string]any
	err := c.Do(ctx, "POST", "/api/stop", map[string]any{"bot_id": botID}, true, &out)
	return out, err
}
func (c *Client) ListCampaigns(ctx context.Context) (map[string]any, error) {
	var out map[string]any
	err := c.Do(ctx, "GET", "/api/campaigns", nil, true, &out)
	return out, err
}
func (c *Client) GetCampaign(ctx context.Context, id string) (map[string]any, error) {
	var out map[string]any
	err := c.Do(ctx, "GET", "/api/campaigns/"+url.PathEscape(id), nil, true, &out)
	return out, err
}
func (c *Client) ConfigureCleanup(ctx context.Context, enabled bool, callbackURL, secret string) (map[string]any, error) {
	var out map[string]any
	err := c.Do(ctx, "PUT", "/api/integrations/cleanup", map[string]any{"enabled": enabled, "callback_url": callbackURL, "secret": secret}, true, &out)
	return out, err
}

func VerifyWebhookSecret(received, expected string) bool {
	if received == "" || expected == "" {
		return false
	}
	a := sha256.Sum256([]byte(received))
	b := sha256.Sum256([]byte(expected))
	return hmac.Equal(a[:], b[:])
}
