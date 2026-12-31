package com.carlloscabrall.contacore;
import com.fasterxml.jackson.databind.*;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.*;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;
@SpringBootTest @AutoConfigureMockMvc
class ContaCoreIntegrationTest {
  @Autowired MockMvc mvc; @Autowired ObjectMapper json;
  private JsonNode call(MockHttpServletRequestBuilder b,int status) throws Exception {
    String body=mvc.perform(b).andExpect(status().is(status)).andReturn().getResponse().getContentAsString();
    return body.isBlank()?json.createObjectNode():json.readTree(body);
  }
  private JsonNode register(String email) throws Exception {
    return call(post("/api/auth/register").contentType(MediaType.APPLICATION_JSON)
      .content("{\"name\":\"Teste\",\"email\":\""+email+"\",\"password\":\"senha-forte-123\"}"),200);
  }
  private JsonNode account(String token) throws Exception {
    return call(get("/api/accounts").header("Authorization","Bearer "+token),200).get(0);
  }
  @Test void fluxoCompletoTransferenciaIdempotente() throws Exception {
    var a=register("a"+System.nanoTime()+"@teste.com"); var b=register("b"+System.nanoTime()+"@teste.com");
    String ta=a.get("token").asText(), tb=b.get("token").asText();
    var accA=account(ta); var accB=account(tb);
    call(post("/api/accounts/"+accA.get("id").asText()+"/deposit").header("Authorization","Bearer "+ta)
      .contentType(MediaType.APPLICATION_JSON).content("{\"amountCents\":100000}"),200);
    String payload="{\"fromAccountId\":\""+accA.get("id").asText()+"\",\"toAccountNumber\":\""+accB.get("number").asText()+"\",\"amountCents\":25000}";
    var t1=call(post("/api/transfers").header("Authorization","Bearer "+ta).header("Idempotency-Key","chave-1")
      .contentType(MediaType.APPLICATION_JSON).content(payload),200);
    var t2=call(post("/api/transfers").header("Authorization","Bearer "+ta).header("Idempotency-Key","chave-1")
      .contentType(MediaType.APPLICATION_JSON).content(payload),200);
    assertThat(t2.get("transferId").asText()).isEqualTo(t1.get("transferId").asText());
    assertThat(account(ta).get("balanceCents").asLong()).isEqualTo(75000);
    assertThat(account(tb).get("balanceCents").asLong()).isEqualTo(25000);
    var st=call(get("/api/accounts/"+accB.get("id").asText()+"/statement").header("Authorization","Bearer "+tb),200);
    assertThat(st.get("totalElements").asLong()).isEqualTo(1);
  }
  @Test void saldoInsuficienteRecusado() throws Exception {
    var a=register("c"+System.nanoTime()+"@teste.com"); var b=register("d"+System.nanoTime()+"@teste.com");
    String ta=a.get("token").asText();
    var accA=account(ta); var accB=account(b.get("token").asText());
    mvc.perform(post("/api/transfers").header("Authorization","Bearer "+ta).header("Idempotency-Key","sem-saldo")
      .contentType(MediaType.APPLICATION_JSON)
      .content("{\"fromAccountId\":\""+accA.get("id").asText()+"\",\"toAccountNumber\":\""+accB.get("number").asText()+"\",\"amountCents\":100}"))
      .andExpect(status().isUnprocessableEntity());
  }
  @Test void semTokenNaoAcessa() throws Exception {
    mvc.perform(get("/api/accounts")).andExpect(status().isForbidden());
  }
  @Test void senhaErradaRecusada() throws Exception {
    register("e"+System.nanoTime()+"@teste.com");
    mvc.perform(post("/api/auth/login").contentType(MediaType.APPLICATION_JSON)
      .content("{\"email\":\"ninguem@teste.com\",\"password\":\"errada-123\"}")).andExpect(status().isUnauthorized());
  }
}
