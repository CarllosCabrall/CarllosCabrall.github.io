import { Module } from '@nestjs/common';
import { AuthController } from './auth/auth.controller';
import { JwtAuthGuard, RolesGuard } from './auth/auth.guard';
import { AuthService } from './auth/auth.service';
import { AdminController, FinanceController } from './finance/finance.controller';
import { FinanceService } from './finance/finance.service';
import { PrismaService } from './prisma/prisma.service';

@Module({
  controllers: [AuthController, FinanceController, AdminController],
  providers: [PrismaService, AuthService, FinanceService, JwtAuthGuard, RolesGuard],
})
export class AppModule {}
