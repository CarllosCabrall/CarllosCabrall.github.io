package com.carlloscabrall.contacore.domain;
import jakarta.persistence.*;
import java.time.Instant;
import java.util.UUID;
public final class Entities {
  private Entities(){}
  @Entity(name="User") @Table(name="users")
  public static class User {
    @Id @GeneratedValue(strategy=GenerationType.UUID) public UUID id;
    @Column(unique=true,nullable=false) public String email;
    @Column(nullable=false) public String passwordHash;
    @Column(nullable=false) public String name;
    public Instant createdAt = Instant.now();
  }
  @Entity(name="Account") @Table(name="accounts")
  public static class Account {
    @Id @GeneratedValue(strategy=GenerationType.UUID) public UUID id;
    @Column(nullable=false) public UUID ownerId;
    @Column(unique=true,nullable=false) public String number;
    @Column(nullable=false) public long balanceCents;
    @Version public long version;
    public Instant createdAt = Instant.now();
  }
  public enum EntryType { DEPOSIT, TRANSFER_OUT, TRANSFER_IN }
  @Entity(name="LedgerEntry") @Table(name="ledger_entries", indexes=@Index(name="idx_ledger_account", columnList="accountId,createdAt"))
  public static class LedgerEntry {
    @Id @GeneratedValue(strategy=GenerationType.UUID) public UUID id;
    @Column(nullable=false) public UUID accountId;
    @Enumerated(EnumType.STRING) @Column(nullable=false) public EntryType type;
    @Column(nullable=false) public long amountCents;
    @Column(nullable=false) public long balanceAfterCents;
    public UUID transferId;
    public String description;
    public Instant createdAt = Instant.now();
  }
  @Entity(name="Transfer") @Table(name="transfers", uniqueConstraints=@UniqueConstraint(name="uq_transfer_idempotency", columnNames={"fromAccountId","idempotencyKey"}))
  public static class Transfer {
    @Id @GeneratedValue(strategy=GenerationType.UUID) public UUID id;
    @Column(nullable=false) public UUID fromAccountId;
    @Column(nullable=false) public UUID toAccountId;
    @Column(nullable=false) public long amountCents;
    @Column(nullable=false) public String idempotencyKey;
    public String description;
    public Instant createdAt = Instant.now();
  }
  @Entity(name="OutboxEvent") @Table(name="outbox_events")
  public static class OutboxEvent {
    @Id @GeneratedValue(strategy=GenerationType.UUID) public UUID id;
    @Column(nullable=false) public String type;
    @Column(nullable=false,length=4000) public String payload;
    public Instant createdAt = Instant.now();
    public Instant publishedAt;
  }
}
