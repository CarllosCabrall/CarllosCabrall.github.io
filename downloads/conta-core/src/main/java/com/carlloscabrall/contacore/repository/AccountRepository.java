package com.carlloscabrall.contacore.repository;
import com.carlloscabrall.contacore.domain.Entities.*;
import jakarta.persistence.LockModeType;
import org.springframework.data.domain.*;
import org.springframework.data.jpa.repository.*;
import java.util.*;
public interface AccountRepository extends JpaRepository<Account,UUID> {
  List<Account> findByOwnerId(UUID ownerId);
  Optional<Account> findByNumber(String number);
  @Lock(LockModeType.PESSIMISTIC_WRITE) @Query("select a from Account a where a.id=:id") Optional<Account> findByIdForUpdate(UUID id);
}
