package egresslog

import "golang.org/x/crypto/cryptobyte"

type helloState int

const (
	helloIncomplete helloState = iota
	helloParsed
	notHello
)

const (
	recordTypeHandshake   = 22
	handshakeClientHello  = 1
	extensionServerName   = 0
	serverNameTypeHostDNS = 0
)

// ClientHello は複数の record に分かれて届くことがあるので、先頭から並んだ handshake record を繋ぐ。
func parseSNI(b []byte) (string, helloState) {
	var handshake []byte
	for {
		if len(b) == 0 {
			break
		}
		if b[0] != recordTypeHandshake {
			if handshake == nil {
				return "", notHello
			}
			break
		}
		if len(b) < 5 {
			break
		}
		n := int(b[3])<<8 | int(b[4])
		if len(b) < 5+n {
			handshake = append(handshake, b[5:]...)
			break
		}
		handshake = append(handshake, b[5:5+n]...)
		b = b[5+n:]
	}
	if len(handshake) == 0 {
		return "", helloIncomplete
	}
	if handshake[0] != handshakeClientHello {
		return "", notHello
	}
	if len(handshake) < 4 {
		return "", helloIncomplete
	}
	n := int(handshake[1])<<16 | int(handshake[2])<<8 | int(handshake[3])
	if len(handshake) < 4+n {
		return "", helloIncomplete
	}
	sni, ok := serverName(cryptobyte.String(handshake[4 : 4+n]))
	if !ok {
		return "", notHello
	}
	return sni, helloParsed
}

func serverName(hello cryptobyte.String) (string, bool) {
	var random, sessionID, ciphers, compression, extensions cryptobyte.String
	var version uint16
	if !hello.ReadUint16(&version) ||
		!hello.ReadBytes((*[]byte)(&random), 32) ||
		!hello.ReadUint8LengthPrefixed(&sessionID) ||
		!hello.ReadUint16LengthPrefixed(&ciphers) ||
		!hello.ReadUint8LengthPrefixed(&compression) {
		return "", false
	}
	if hello.Empty() {
		return "", true
	}
	if !hello.ReadUint16LengthPrefixed(&extensions) {
		return "", false
	}
	for !extensions.Empty() {
		var typ uint16
		var data cryptobyte.String
		if !extensions.ReadUint16(&typ) || !extensions.ReadUint16LengthPrefixed(&data) {
			return "", false
		}
		if typ != extensionServerName {
			continue
		}
		var names cryptobyte.String
		if !data.ReadUint16LengthPrefixed(&names) {
			return "", false
		}
		for !names.Empty() {
			var nameType uint8
			var name cryptobyte.String
			if !names.ReadUint8(&nameType) || !names.ReadUint16LengthPrefixed(&name) {
				return "", false
			}
			if nameType == serverNameTypeHostDNS {
				return string(name), true
			}
		}
	}
	return "", true
}
