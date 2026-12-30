import { Body, Controller, Get, Post, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { z } from 'zod';
import { AuthUser, CurrentUser, parseBody } from '../common/http';
import { JwtAuthGuard } from './auth.guard';
import { AuthService } from './auth.service';

const registerSchema = z.object({
  name: z.string().min(2, 'informe seu nome'),
  email: z.string().email('e-mail inválido'),
  password: z.string().min(8, 'a senha precisa de pelo menos 8 caracteres'),
});
const loginSchema = z.object({
  email: z.string().email('e-mail inválido'),
  password: z.string().min(1, 'informe a senha'),
});
const refreshSchema = z.object({ refreshToken: z.string().min(10) });

@ApiTags('Autenticação')
@Controller('auth')
export class AuthController {
  constructor(private readonly auth: AuthService) {}

  @Post('register')
  @ApiOperation({ summary: 'Criar conta e já receber os tokens de acesso' })
  register(@Body() body: unknown) {
    const data = parseBody(registerSchema, body);
    return this.auth.register(data.name, data.email, data.password);
  }

  @Post('login')
  @ApiOperation({ summary: 'Entrar com e-mail e senha' })
  login(@Body() body: unknown) {
    const data = parseBody(loginSchema, body);
    return this.auth.login(data.email, data.password);
  }

  @Post('refresh')
  @ApiOperation({ summary: 'Renovar a sessão (rotaciona o refresh token)' })
  refresh(@Body() body: unknown) {
    const data = parseBody(refreshSchema, body);
    return this.auth.refresh(data.refreshToken);
  }

  @Post('logout')
  @ApiOperation({ summary: 'Encerrar a sessão revogando o refresh token' })
  logout(@Body() body: unknown) {
    const data = parseBody(refreshSchema, body);
    return this.auth.logout(data.refreshToken);
  }

  @Get('me')
  @UseGuards(JwtAuthGuard)
  @ApiBearerAuth()
  @ApiOperation({ summary: 'Dados do usuário logado' })
  me(@CurrentUser() user: AuthUser) {
    return this.auth.me(user.id);
  }
}
