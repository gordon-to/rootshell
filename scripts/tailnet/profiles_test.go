//go:build rootshell_tailscale

package iosbridge

import (
	"encoding/json"
	"io"
	"net"
	"net/http/httptest"
	"net/netip"
	"sync"
	"testing"
	"time"

	"github.com/trzsz/trzsz-ssh/vpntunnel/tsengine"
	"github.com/trzsz/tsshd/tsshd"
	"tailscale.com/net/netns"
	"tailscale.com/tstest/integration"
	"tailscale.com/tstest/integration/testcontrol"
	"tailscale.com/types/logger"
	"tailscale.com/types/nettype"
)

type profileStore struct{ sync.Map }

func (s *profileStore) ReadState(key string) ([]byte, error) {
	v, _ := s.Load(key)
	data, _ := v.([]byte)
	return data, nil
}

func (s *profileStore) WriteState(key string, value []byte) error {
	s.Store(key, append([]byte(nil), value...))
	return nil
}

func TestConcurrentTailnetProfiles(t *testing.T) {
	netns.SetEnabled(false)
	t.Cleanup(func() { netns.SetEnabled(true) })
	start := func(id, response string) {
		control := &testcontrol.Server{
			AllOnline:      true,
			MagicDNSDomain: "test.ts.net",
			DERPMap:        integration.RunDERPAndSTUN(t, logger.Discard, "127.0.0.1"),
			Logf:           logger.Discard,
		}
		control.HTTPTestServer = httptest.NewServer(control)
		t.Cleanup(control.HTTPTestServer.Close)
		url := control.HTTPTestServer.URL
		peer, err := tsengine.Start(tsengine.Config{
			ControlURL: url,
			Prefs:      tsengine.Prefs{Hostname: "server"},
			StateDir:   t.TempDir(),
			Store:      &profileStore{},
			Started: func(e *tsengine.Engine) {
				e.Netstack.GetTCPHandlerForFlow = func(_, dst netip.AddrPort) (func(net.Conn), bool) {
					if dst.Port() != 8080 {
						return nil, false
					}
					return func(c net.Conn) {
						defer c.Close()
						io.WriteString(c, response)
						io.Copy(c, c)
					}, true
				}
				e.Netstack.GetUDPHandlerForFlow = func(_, dst netip.AddrPort) (func(nettype.ConnPacketConn), bool) {
					if dst.Port() != 8080 {
						return nil, false
					}
					return func(c nettype.ConnPacketConn) {
						defer c.Close()
						c.SetDeadline(time.Now().Add(10 * time.Second))
						var b [1]byte
						if _, err := c.Read(b[:]); err == nil {
							io.WriteString(c, response)
						}
					}, true
				}
			},
		})
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(peer.Close)
		config, err := json.Marshal(map[string]string{"hostname": "client", "controlURL": url, "stateDir": t.TempDir()})
		if err != nil {
			t.Fatal(err)
		}
		if err := TailnetProfileStart(id, string(config), &profileStore{}, nil); err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { TailnetProfileStop(id) })
		deadline := time.Now().Add(30 * time.Second)
		for TailnetProfileResolve(id, "server") == "" {
			if time.Now().After(deadline) {
				t.Fatalf("profile %q never saw server: %s", id, profileBackend(id).statusJSON())
			}
			time.Sleep(100 * time.Millisecond)
		}
	}
	connect := func(id, want string) net.Conn {
		fd, err := TailnetProfileDialTCP(id, "server", 8080, 10000)
		if err != nil {
			t.Fatal(err)
		}
		c := fdConn(t, fd)
		t.Cleanup(func() { c.Close() })
		c.SetDeadline(time.Now().Add(10 * time.Second))
		buf := make([]byte, len(want))
		if _, err := io.ReadFull(c, buf); err != nil || string(buf) != want {
			t.Fatalf("profile %q got %q, %v, want %q", id, buf, err, want)
		}
		return c
	}
	start("", "home")
	start("work", "work")
	home := connect("", "home")
	connect("work", "work")
	for id, want := range map[string]string{"": "home", "work": "work"} {
		fd, err := TailnetProfileDialUDP(id, "server", 8080, 0, 10000)
		if err != nil {
			t.Fatal(err)
		}
		c := fdConn(t, fd)
		defer c.Close()
		c.SetDeadline(time.Now().Add(10 * time.Second))
		if _, err := c.Write([]byte("?")); err != nil {
			t.Fatal(err)
		}
		var buf [16]byte
		n, err := c.Read(buf[:])
		if err != nil || string(buf[:n]) != want {
			t.Fatalf("UDP profile %q got %q, %v, want %q", id, buf[:n], err, want)
		}
	}
	opts := &tsshd.UdpClientOptions{}
	useTailnetForTransport(opts, "server", "work")
	TailnetProfileStop("work")
	if _, err := TailnetProfileDialTCP("work", "server", 8080, 1000); err == nil {
		t.Fatal("stopped profile used another network")
	}
	if _, err := opts.DialUDP("udp", "server:8080", time.Second); err == nil {
		t.Fatal("reconnect allowed direct UDP fallback")
	}
	if _, err := opts.DialTCP("tcp", "server:8080", time.Second); err == nil {
		t.Fatal("reconnect allowed direct TCP fallback")
	}
	if _, err := home.Write([]byte("ok")); err != nil {
		t.Fatal(err)
	}
	var echo [2]byte
	if _, err := io.ReadFull(home, echo[:]); err != nil || string(echo[:]) != "ok" {
		t.Fatalf("primary socket failed after stopping work: %q, %v", echo, err)
	}
}
