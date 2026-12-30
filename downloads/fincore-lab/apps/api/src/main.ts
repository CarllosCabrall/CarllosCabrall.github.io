import { Logger } from '@nestjs/common';
import { NestFactory } from '@nestjs/core';
import { DocumentBuilder, SwaggerModule } from '@nestjs/swagger';
import { AppModule } from './app.module';

async function bootstrap(): Promise<void> {
  const app = await NestFactory.create(AppModule);
  app.enableCors({
    origin: (process.env.WEB_ORIGIN ?? 'http://localhost:5173').split(','),
    credentials: true,
  });

  const config = new DocumentBuilder()
    .setTitle('FinCore Lab API')
    .setDescription(
      'API do sistema financeiro FinCore Lab: autenticação JWT com refresh token, ' +
        'contas, categorias, transações, transferência entre contas com idempotência e dashboard.',
    )
    .setVersion('1.0.0')
    .addBearerAuth()
    .build();
  SwaggerModule.setup('docs', app, SwaggerModule.createDocument(app, config));

  const port = Number(process.env.PORT ?? 3333);
  await app.listen(port);
  Logger.log(`FinCore Lab API em http://localhost:${port} (Swagger em /docs)`, 'Bootstrap');
}

void bootstrap();
