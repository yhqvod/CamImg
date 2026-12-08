// CamImg macOS 端 SFTP 接收服务：与 Android MINA SSHD 行为对齐。
// 相机通过 WiFi 连上来，把 RAW/JPEG 推到 incoming 目录。
package main

import (
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"encoding/pem"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"os"
	"path/filepath"
	"sync"

	"github.com/pkg/sftp"
	"golang.org/x/crypto/ssh"
)

var (
	mu      sync.Mutex
	server  *ssh.ServerConfig
	rootDir string
	port    int
	user    string
	pass    string
)

func hostSigner(path string) (ssh.Signer, error) {
	if b, err := os.ReadFile(path); err == nil {
		if s, e := ssh.ParsePrivateKey(b); e == nil {
			return s, nil
		}
	}
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil { return nil, err }
	der := x509.MarshalPKCS1PrivateKey(key)
	pemBytes := pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: der})
	if err := os.WriteFile(path, pemBytes, 0600); err != nil { return nil, err }
	return ssh.NewSignerFromKey(key)
}

func safePath(p string) string {
	clean := filepath.Clean(filepath.FromSlash(p))
	for clean == "." || clean == ".." || len(clean) >= 2 && clean[:2] == ".." {
		clean = clean[2:]
		if len(clean) == 0 { clean = "." }
	}
	return filepath.Join(rootDir, clean)
}

func handleClient(conn net.Conn, config *ssh.ServerConfig) {
	defer conn.Close()
	sc, chans, reqs, err := ssh.NewServerConn(conn, config)
	if err != nil { log.Printf("handshake: %v", err); return }
	defer sc.Close()
	go ssh.DiscardRequests(reqs)
	for newChan := range chans {
		if newChan.ChannelType() != "session" {
			newChan.Reject(ssh.UnknownChannelType, "only session"); continue
		}
		ch, requests, err := newChan.Accept()
		if err != nil { continue }
		go func(ch ssh.Channel, in <-chan *ssh.Request) {
			defer ch.Close()
			for req := range in {
				if req.Type != "subsystem" || len(req.Payload) < 4 {
					req.Reply(false, nil); continue
				}
				if len(req.Payload) < 8 || string(req.Payload[4:8]) != "sftp" {
					req.Reply(false, nil); continue
				}
				req.Reply(true, nil)
				srv, err := sftp.NewServer(ch, sftp.WithServerWorkingDirectory(rootDir))
				if err != nil { return }
				if err := srv.Serve(); err != nil && err != io.EOF {
					log.Printf("sftp: %v", err)
				}
				srv.Close()
				return
			}
		}(ch, requests)
	}
}

func main() {
	flag.IntVar(&port, "port", 2222, "监听端口")
	flag.StringVar(&user, "user", "camimg", "用户名")
	flag.StringVar(&pass, "pass", "camimg", "密码")
	flag.StringVar(&rootDir, "root", "", "接收目录")
	hostKey := flag.String("hostkey", "", "host key 路径")
	flag.Parse()
	if rootDir == "" { log.Fatal("缺少 -root") }
	if err := os.MkdirAll(rootDir, 0755); err != nil { log.Fatal(err) }
	abs, _ := filepath.Abs(rootDir)
	rootDir = abs

	signer, err := hostSigner(*hostKey)
	if err != nil { log.Fatal(err) }
	cfg := &ssh.ServerConfig{
		PasswordCallback: func(c ssh.ConnMetadata, password []byte) (*ssh.Permissions, error) {
			if c.User() == user && string(password) == pass { return nil, nil }
			return nil, fmt.Errorf("认证失败")
		},
	}
	cfg.AddHostKey(signer)

	ln, err := net.Listen("tcp", fmt.Sprintf("0.0.0.0:%d", port))
	if err != nil { log.Fatal(err) }
	fmt.Printf("LISTENING %d\n", port)
	os.Stdout.Sync()
	for {
		c, err := ln.Accept()
		if err != nil { continue }
		go handleClient(c, cfg)
	}
}
