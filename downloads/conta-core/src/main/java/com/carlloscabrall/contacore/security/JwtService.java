package com.carlloscabrall.contacore.security;
import io.jsonwebtoken.*;
import io.jsonwebtoken.security.Keys;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;
import javax.crypto.SecretKey;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.*;
@Service
public class JwtService {
  private final SecretKey key; private final long ttlSeconds;
  public JwtService(@Value("${contacore.jwt.secret}") String secret, @Value("${contacore.jwt.ttl-seconds:900}") long ttl){
    this.key = Keys.hmacShaKeyFor(secret.getBytes(StandardCharsets.UTF_8)); this.ttlSeconds = ttl;
  }
  public String issue(UUID userId, String email){
    Instant now = Instant.now();
    return Jwts.builder().subject(userId.toString()).claim("email",email)
      .issuedAt(Date.from(now)).expiration(Date.from(now.plusSeconds(ttlSeconds))).signWith(key).compact();
  }
  public UUID parseUserId(String token){
    String sub = Jwts.parser().verifyWith(key).build().parseSignedClaims(token).getPayload().getSubject();
    return UUID.fromString(sub);
  }
}
