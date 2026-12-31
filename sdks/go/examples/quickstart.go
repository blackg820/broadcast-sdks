package main

import (
	"context"
	"fmt"
	"os"
	broadcastsdk "github.com/blackt-uk/broadcast-sdk-go"
)

func main() {
	c, err := broadcastsdk.NewClient(broadcastsdk.Config{APIKey: os.Getenv("BROADCAST_API_KEY")})
	if err != nil {
		fmt.Println("Init error:", err)
		return
	}
	fmt.Println(c.Health(context.Background()))
}
