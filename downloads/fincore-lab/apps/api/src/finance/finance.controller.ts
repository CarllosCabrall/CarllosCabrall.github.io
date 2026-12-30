import {
  Body,
  Controller,
  Delete,
  Get,
  Param,
  Patch,
  Post,
  Query,
  UseGuards,
} from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiQuery, ApiTags } from '@nestjs/swagger';
import { z } from 'zod';
import { AuthUser, CurrentUser, pagination, parseBody, Roles } from '../common/http';
import { JwtAuthGuard, RolesGuard } from '../auth/auth.guard';
import { PrismaService } from '../prisma/prisma.service';
import { FinanceService } from './finance.service';

const accountSchema = z.object({
  name: z.string().min(2, 'informe o nome da conta'),
  type: z.enum(['CHECKING', 'SAVINGS', 'CASH', 'CREDIT_CARD', 'INVESTMENT']),
  color: z.string().regex(/^#[0-9a-fA-F]{6}$/).optional(),
  initialBalanceCents: z.number().int().optional(),
});
const accountPatchSchema = accountSchema.partial().omit({ initialBalanceCents: true });

const categorySchema = z.object({
  name: z.string().min(2, 'informe o nome da categoria'),
  kind: z.enum(['INCOME', 'EXPENSE']),
  color: z.string().regex(/^#[0-9a-fA-F]{6}$/).optional(),
  icon: z.string().max(30).optional(),
});
const categoryPatchSchema = categorySchema.partial().omit({ kind: true });

const transactionSchema = z.object({
  accountId: z.string().min(1),
  categoryId: z.string().min(1).nullable().optional(),
  type: z.enum(['INCOME', 'EXPENSE']),
  amountCents: z.number().int().positive('o valor deve ser maior que zero'),
  description: z.string().min(2, 'descreva o lançamento'),
  date: z.string().min(8),
});
const transactionPatchSchema = transactionSchema.partial();

const transferSchema = z.object({
  fromAccountId: z.string().min(1),
  toAccountId: z.string().min(1),
  amountCents: z.number().int().positive('o valor deve ser maior que zero'),
  description: z.string().max(120).optional(),
  date: z.string().min(8),
  idempotencyKey: z.string().min(8, 'informe a chave de idempotência').max(120),
});

@ApiTags('Finanças')
@ApiBearerAuth()
@UseGuards(JwtAuthGuard, RolesGuard)
@Controller()
export class FinanceController {
  constructor(private readonly finance: FinanceService) {}

  // Contas
  @Get('accounts')
  @ApiOperation({ summary: 'Listar contas do usuário com saldo atual' })
  listAccounts(@CurrentUser() user: AuthUser) {
    return this.finance.listAccounts(user.id);
  }

  @Post('accounts')
  @ApiOperation({ summary: 'Criar conta (saldo inicial vira lançamento)' })
  createAccount(@CurrentUser() user: AuthUser, @Body() body: unknown) {
    return this.finance.createAccount(user.id, parseBody(accountSchema, body));
  }

  @Patch('accounts/:id')
  @ApiOperation({ summary: 'Editar nome, tipo ou cor da conta' })
  updateAccount(@CurrentUser() user: AuthUser, @Param('id') id: string, @Body() body: unknown) {
    return this.finance.updateAccount(user.id, id, parseBody(accountPatchSchema, body));
  }

  @Delete('accounts/:id')
  @ApiOperation({ summary: 'Excluir conta vazia ou arquivar conta com histórico' })
  deleteAccount(@CurrentUser() user: AuthUser, @Param('id') id: string) {
    return this.finance.deleteAccount(user.id, id);
  }

  // Categorias
  @Get('categories')
  @ApiOperation({ summary: 'Listar categorias de receita e despesa' })
  listCategories(@CurrentUser() user: AuthUser) {
    return this.finance.listCategories(user.id);
  }

  @Post('categories')
  @ApiOperation({ summary: 'Criar categoria' })
  createCategory(@CurrentUser() user: AuthUser, @Body() body: unknown) {
    return this.finance.createCategory(user.id, parseBody(categorySchema, body));
  }

  @Patch('categories/:id')
  @ApiOperation({ summary: 'Editar categoria' })
  updateCategory(@CurrentUser() user: AuthUser, @Param('id') id: string, @Body() body: unknown) {
    return this.finance.updateCategory(user.id, id, parseBody(categoryPatchSchema, body));
  }

  @Delete('categories/:id')
  @ApiOperation({ summary: 'Excluir categoria (lançamentos ficam sem categoria)' })
  deleteCategory(@CurrentUser() user: AuthUser, @Param('id') id: string) {
    return this.finance.deleteCategory(user.id, id);
  }

  // Transações / extrato
  @Get('transactions')
  @ApiOperation({ summary: 'Extrato paginado com filtros' })
  @ApiQuery({ name: 'page', required: false })
  @ApiQuery({ name: 'pageSize', required: false })
  @ApiQuery({ name: 'accountId', required: false })
  @ApiQuery({ name: 'categoryId', required: false })
  @ApiQuery({ name: 'type', required: false })
  @ApiQuery({ name: 'search', required: false })
  @ApiQuery({ name: 'from', required: false })
  @ApiQuery({ name: 'to', required: false })
  listTransactions(@CurrentUser() user: AuthUser, @Query() query: Record<string, string>) {
    return this.finance.listTransactions(
      user.id,
      {
        accountId: query.accountId,
        categoryId: query.categoryId,
        type: query.type,
        search: query.search,
        from: query.from,
        to: query.to,
      },
      pagination(query),
    );
  }

  @Post('transactions')
  @ApiOperation({ summary: 'Lançar receita ou despesa (ajusta o saldo na mesma transação)' })
  createTransaction(@CurrentUser() user: AuthUser, @Body() body: unknown) {
    return this.finance.createTransaction(user.id, parseBody(transactionSchema, body));
  }

  @Patch('transactions/:id')
  @ApiOperation({ summary: 'Editar lançamento estornando e reaplicando o saldo' })
  updateTransaction(@CurrentUser() user: AuthUser, @Param('id') id: string, @Body() body: unknown) {
    return this.finance.updateTransaction(user.id, id, parseBody(transactionPatchSchema, body));
  }

  @Delete('transactions/:id')
  @ApiOperation({ summary: 'Excluir lançamento e estornar o saldo' })
  deleteTransaction(@CurrentUser() user: AuthUser, @Param('id') id: string) {
    return this.finance.deleteTransaction(user.id, id);
  }

  // Transferências
  @Get('transfers')
  @ApiOperation({ summary: 'Histórico de transferências entre contas' })
  listTransfers(@CurrentUser() user: AuthUser, @Query() query: Record<string, string>) {
    return this.finance.listTransfers(user.id, pagination(query));
  }

  @Post('transfers')
  @ApiOperation({
    summary: 'Transferir entre contas (transação de banco + chave de idempotência)',
  })
  createTransfer(@CurrentUser() user: AuthUser, @Body() body: unknown) {
    return this.finance.createTransfer(user.id, parseBody(transferSchema, body));
  }

  @Delete('transfers/:id')
  @ApiOperation({ summary: 'Excluir transferência estornando os dois saldos' })
  deleteTransfer(@CurrentUser() user: AuthUser, @Param('id') id: string) {
    return this.finance.deleteTransfer(user.id, id);
  }

  // Dashboard
  @Get('dashboard/summary')
  @ApiOperation({ summary: 'Resumo do mês: saldos, receitas, despesas, categorias e série de 6 meses' })
  @ApiQuery({ name: 'month', required: false, example: '2026-12' })
  dashboard(@CurrentUser() user: AuthUser, @Query('month') month?: string) {
    return this.finance.dashboard(user.id, month);
  }
}

@ApiTags('Administração')
@ApiBearerAuth()
@UseGuards(JwtAuthGuard, RolesGuard)
@Controller('admin')
export class AdminController {
  constructor(private readonly prisma: PrismaService) {}

  @Get('users')
  @Roles('ADMIN')
  @ApiOperation({ summary: 'Listar usuários (somente admin)' })
  async listUsers(@Query() query: Record<string, string>) {
    const page = pagination(query);
    const [items, total] = await Promise.all([
      this.prisma.user.findMany({
        select: { id: true, name: true, email: true, role: true, createdAt: true },
        orderBy: { createdAt: 'asc' },
        skip: page.skip,
        take: page.take,
      }),
      this.prisma.user.count(),
    ]);
    return { items, total, page: page.page, pageSize: page.pageSize };
  }

  @Patch('users/:id/role')
  @Roles('ADMIN')
  @ApiOperation({ summary: 'Alterar o papel de um usuário (somente admin)' })
  async updateRole(@Param('id') id: string, @Body() body: unknown) {
    const data = parseBody(z.object({ role: z.enum(['USER', 'ADMIN']) }), body);
    return this.prisma.user.update({
      where: { id },
      data: { role: data.role },
      select: { id: true, name: true, email: true, role: true, createdAt: true },
    });
  }
}
