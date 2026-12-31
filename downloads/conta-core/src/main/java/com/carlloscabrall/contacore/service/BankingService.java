package com.carlloscabrall.contacore.service;
import com.carlloscabrall.contacore.domain.Entities.*;
import com.carlloscabrall.contacore.repository.*;
import org.springframework.data.domain.*;
import org.springframework.http.HttpStatus;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;
import java.security.SecureRandom;
import java.util.*;
@Service
public class BankingService {
  private final UserRepository users; private final AccountRepository accounts;
  private final LedgerRepository ledger; private final TransferRepository transfers;
  private final OutboxRepository outbox; private final PasswordEncoder encoder;
  private final SecureRandom random = new SecureRandom();
  public BankingService(UserRepository u, AccountRepository a, LedgerRepository l, TransferRepository t, OutboxRepository o, PasswordEncoder e){
    users=u; accounts=a; ledger=l; transfers=t; outbox=o; encoder=e;
  }
  @Transactional public User register(String name,String email,String password){
    if (users.findByEmail(email).isPresent()) throw new ResponseStatusException(HttpStatus.CONFLICT,"E-mail já cadastrado");
    User u=new User(); u.name=name; u.email=email.toLowerCase(); u.passwordHash=encoder.encode(password);
    users.save(u);
    Account a=new Account(); a.ownerId=u.id; a.number=String.format("%06d-%d",100000+random.nextInt(900000),random.nextInt(10)); a.balanceCents=0;
    accounts.save(a); return u;
  }
  public User authenticate(String email,String password){
    User u=users.findByEmail(email.toLowerCase()).orElseThrow(()->new ResponseStatusException(HttpStatus.UNAUTHORIZED,"Credenciais inválidas"));
    if(!encoder.matches(password,u.passwordHash)) throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,"Credenciais inválidas");
    return u;
  }
  public List<Account> myAccounts(UUID owner){ return accounts.findByOwnerId(owner); }
  private Account ownedForUpdate(UUID owner,UUID accountId){
    Account a=accounts.findByIdForUpdate(accountId).orElseThrow(()->new ResponseStatusException(HttpStatus.NOT_FOUND,"Conta não encontrada"));
    if(!a.ownerId.equals(owner)) throw new ResponseStatusException(HttpStatus.FORBIDDEN,"Conta de outro usuário");
    return a;
  }
  @Transactional public LedgerEntry deposit(UUID owner,UUID accountId,long amountCents,String description){
    if(amountCents<=0) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Valor deve ser positivo");
    Account a=ownedForUpdate(owner,accountId); a.balanceCents+=amountCents; accounts.save(a);
    return addEntry(a,EntryType.DEPOSIT,amountCents,null,description);
  }
  @Transactional public Transfer transfer(UUID owner,UUID fromId,String toNumber,long amountCents,String idempotencyKey,String description){
    if(amountCents<=0) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Valor deve ser positivo");
    if(idempotencyKey==null||idempotencyKey.isBlank()) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Idempotency-Key é obrigatório");
    var existing=transfers.findByFromAccountIdAndIdempotencyKey(fromId,idempotencyKey);
    if(existing.isPresent()) return existing.get();
    Account toRef=accounts.findByNumber(toNumber).orElseThrow(()->new ResponseStatusException(HttpStatus.NOT_FOUND,"Conta de destino não encontrada"));
    if(toRef.id.equals(fromId)) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Destino igual à origem");
    // trava as duas contas sempre na mesma ordem (por id) para evitar deadlock
    UUID first=fromId.compareTo(toRef.id)<0?fromId:toRef.id, second=first.equals(fromId)?toRef.id:fromId;
    Account a1=accounts.findByIdForUpdate(first).orElseThrow(), a2=accounts.findByIdForUpdate(second).orElseThrow();
    Account from=fromId.equals(a1.id)?a1:a2, to=from==a1?a2:a1;
    if(!from.ownerId.equals(owner)) throw new ResponseStatusException(HttpStatus.FORBIDDEN,"Conta de outro usuário");
    if(from.balanceCents<amountCents) throw new ResponseStatusException(HttpStatus.UNPROCESSABLE_ENTITY,"Saldo insuficiente");
    from.balanceCents-=amountCents; to.balanceCents+=amountCents; accounts.save(from); accounts.save(to);
    Transfer t=new Transfer(); t.fromAccountId=from.id; t.toAccountId=to.id; t.amountCents=amountCents; t.idempotencyKey=idempotencyKey; t.description=description;
    transfers.save(t);
    addEntry(from,EntryType.TRANSFER_OUT,-amountCents,t.id,description);
    addEntry(to,EntryType.TRANSFER_IN,amountCents,t.id,description);
    OutboxEvent ev=new OutboxEvent(); ev.type="transfer.completed";
    ev.payload="{\"transferId\":\""+t.id+"\",\"fromAccountId\":\""+from.id+"\",\"toAccountId\":\""+to.id+"\",\"amountCents\":"+amountCents+"}";
    outbox.save(ev);
    return t;
  }
  private LedgerEntry addEntry(Account a,EntryType type,long amount,UUID transferId,String description){
    LedgerEntry e=new LedgerEntry(); e.accountId=a.id; e.type=type; e.amountCents=amount; e.balanceAfterCents=a.balanceCents; e.transferId=transferId; e.description=description;
    return ledger.save(e);
  }
  public Page<LedgerEntry> statement(UUID owner,UUID accountId,int page,int size){
    Account a=accounts.findById(accountId).orElseThrow(()->new ResponseStatusException(HttpStatus.NOT_FOUND,"Conta não encontrada"));
    if(!a.ownerId.equals(owner)) throw new ResponseStatusException(HttpStatus.FORBIDDEN,"Conta de outro usuário");
    return ledger.findByAccountIdOrderByCreatedAtDesc(accountId,PageRequest.of(page,Math.min(size,100)));
  }
}
