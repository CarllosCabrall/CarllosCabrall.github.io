package com.carlloscabrall.contacore.repository;
import com.carlloscabrall.contacore.domain.Entities.*;
import jakarta.persistence.LockModeType;
import org.springframework.data.domain.*;
import org.springframework.data.jpa.repository.*;
import java.util.*;
public interface LedgerRepository extends JpaRepository<LedgerEntry,UUID> { Page<LedgerEntry> findByAccountIdOrderByCreatedAtDesc(UUID accountId, Pageable p); }
