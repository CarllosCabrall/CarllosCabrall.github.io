package com.carlloscabrall.contacore.service;
import com.carlloscabrall.contacore.repository.OutboxRepository;
import org.slf4j.*;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;
import java.time.Instant;
/** Publica eventos do outbox no Kafka quando habilitado; sem Kafka, registra em log (perfil local). */
@Component
public class OutboxPublisher {
  private static final Logger log=LoggerFactory.getLogger(OutboxPublisher.class);
  private final OutboxRepository outbox; private final KafkaTemplate<String,String> kafka; private final boolean kafkaEnabled;
  public OutboxPublisher(OutboxRepository o, KafkaTemplate<String,String> k, @Value("${contacore.kafka.enabled:false}") boolean enabled){
    outbox=o; kafka=k; kafkaEnabled=enabled;
  }
  @Scheduled(fixedDelayString="${contacore.outbox.delay-ms:5000}") @Transactional
  public void publish(){
    for(var ev: outbox.findTop50ByPublishedAtIsNullOrderByCreatedAtAsc()){
      if(kafkaEnabled) kafka.send("contacore."+ev.type, ev.id.toString(), ev.payload);
      else log.info("outbox {} {}", ev.type, ev.payload);
      ev.publishedAt=Instant.now(); outbox.save(ev);
    }
  }
}
