package com.carlloscabrall.contacore.web;
import com.carlloscabrall.contacore.domain.Entities.*;
import com.carlloscabrall.contacore.security.JwtService;
import com.carlloscabrall.contacore.service.BankingService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.data.domain.Page;
import org.springframework.security.core.Authentication;
import org.springframework.web.bind.annotation.*;
import java.util.*;
@RestController @RequestMapping("/api")
public class Controllers {
  private final BankingService bank; private final JwtService jwt;
  public Controllers(BankingService b, JwtService j){ bank=b; jwt=j; }
  public record Register(@NotBlank String name,@Email String email,@Size(min=8) String password){}
  public record Login(@Email String email,@NotBlank String password){}
  public record Amount(@Positive long amountCents,String description){}
  public record TransferReq(@NotNull UUID fromAccountId,@NotBlank String toAccountNumber,@Positive long amountCents,String description){}
  private UUID uid(Authentication a){ return (UUID)a.getPrincipal(); }
  @PostMapping("/auth/register") public Map<String,Object> register(@Valid @RequestBody Register r){
    User u=bank.register(r.name(),r.email(),r.password());
    return Map.of("id",u.id,"email",u.email,"token",jwt.issue(u.id,u.email));
  }
  @PostMapping("/auth/login") public Map<String,Object> login(@Valid @RequestBody Login r){
    User u=bank.authenticate(r.email(),r.password());
    return Map.of("id",u.id,"email",u.email,"token",jwt.issue(u.id,u.email));
  }
  @GetMapping("/accounts") public List<Map<String,Object>> accounts(Authentication a){
    return bank.myAccounts(uid(a)).stream().map(x->Map.<String,Object>of("id",x.id,"number",x.number,"balanceCents",x.balanceCents)).toList();
  }
  @PostMapping("/accounts/{id}/deposit") public Map<String,Object> deposit(Authentication a,@PathVariable UUID id,@Valid @RequestBody Amount r){
    LedgerEntry e=bank.deposit(uid(a),id,r.amountCents(),r.description());
    return Map.of("entryId",e.id,"balanceCents",e.balanceAfterCents);
  }
  @PostMapping("/transfers") public Map<String,Object> transfer(Authentication a,@RequestHeader("Idempotency-Key") String key,@Valid @RequestBody TransferReq r){
    Transfer t=bank.transfer(uid(a),r.fromAccountId(),r.toAccountNumber(),r.amountCents(),key,r.description());
    return Map.of("transferId",t.id,"fromAccountId",t.fromAccountId,"toAccountId",t.toAccountId,"amountCents",t.amountCents,"createdAt",t.createdAt.toString());
  }
  @GetMapping("/accounts/{id}/statement") public Map<String,Object> statement(Authentication a,@PathVariable UUID id,@RequestParam(defaultValue="0") int page,@RequestParam(defaultValue="20") int size){
    Page<LedgerEntry> p=bank.statement(uid(a),id,page,size);
    return Map.of("page",p.getNumber(),"totalElements",p.getTotalElements(),
      "items",p.getContent().stream().map(e->Map.<String,Object>of("id",e.id,"type",e.type.name(),"amountCents",e.amountCents,"balanceAfterCents",e.balanceAfterCents,"createdAt",e.createdAt.toString())).toList());
  }
}
