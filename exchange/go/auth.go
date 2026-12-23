package main

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"strconv"
	"strings"
)

func signToken(secret string, userID int) string {
	id := strconv.Itoa(userID)
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write([]byte(id))
	return id + "." + hex.EncodeToString(mac.Sum(nil))
}

// verifyToken returns the user id in a valid Authorization header.
func verifyToken(secret, header string) (int, bool) {
	token, isBearer := strings.CutPrefix(header, "Bearer ")
	id, _, hasSignature := strings.Cut(token, ".")
	if !isBearer || !hasSignature {
		return 0, false
	}
	userID, ok := parseID(id)
	if id == "0" {
		ok = true
	}
	return userID, ok && hmac.Equal([]byte(token), []byte(signToken(secret, userID)))
}

// parseID accepts [1-9][0-9]{0,8}.
func parseID(s string) (int, bool) {
	n, ok := parseDigits(s)
	return n, ok && s[0] != '0'
}

// parseDigits accepts [0-9]{1,9}.
func parseDigits(s string) (int, bool) {
	if len(s) == 0 || len(s) > 9 {
		return 0, false
	}
	n := 0
	for _, c := range []byte(s) {
		if c < '0' || c > '9' {
			return 0, false
		}
		n = n*10 + int(c-'0')
	}
	return n, true
}
