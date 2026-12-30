import {
  ConflictException,
  Injectable,
  UnauthorizedException,
} from '@nestjs/common';
import * as bcrypt from 'bcryptjs';
import { createHash, randomBytes } from 'crypto';
import * as jwt from 'jsonwebtoken';
import { PrismaService } from '../prisma/prisma.service';

const ACCESS_TOKEN_TTL = '15m';
const REFRESH_TOKEN_DAYS = 30;

export interface PublicUser {
  id: string;
  name: string;
  email: string;
  role: 'USER' | 'ADMIN';
  createdAt: Date;
}

export interface AuthResult {
  user: PublicUser;
  accessToken: string;
  refreshToken: string;
}

function sha256(value: string): string {
  return createHash('sha256').update(value).digest('hex');
}

@Injectable()
export class AuthService {
  constructor(private readonly prisma: PrismaService) {}

  private jwtSecret(): string {
    return process.env.JWT_SECRET ?? 'dev-only-secret-troque-em-producao';
  }

  private toPublic(user: {
    id: string;
    name: string;
    email: string;
    role: 'USER' | 'ADMIN';
    createdAt: Date;
  }): PublicUser {
    return { id: user.id, name: user.name, email: user.email, role: user.role, createdAt: user.createdAt };
  }

  private async issueTokens(user: PublicUser): Promise<AuthResult> {
    const accessToken = jwt.sign(
      { sub: user.id, email: user.email, role: user.role },
      this.jwtSecret(),
      { expiresIn: ACCESS_TOKEN_TTL },
    );
    const refreshToken = randomBytes(48).toString('base64url');
    await this.prisma.refreshToken.create({
      data: {
        userId: user.id,
        tokenHash: sha256(refreshToken),
        expiresAt: new Date(Date.now() + REFRESH_TOKEN_DAYS * 24 * 60 * 60 * 1000),
      },
    });
    return { user, accessToken, refreshToken };
  }

  async register(name: string, email: string, password: string): Promise<AuthResult> {
    const normalizedEmail = email.trim().toLowerCase();
    const existing = await this.prisma.user.findUnique({ where: { email: normalizedEmail } });
    if (existing) throw new ConflictException('Já existe uma conta com este e-mail.');

    const passwordHash = await bcrypt.hash(password, 12);
    const user = await this.prisma.user.create({
      data: { name: name.trim(), email: normalizedEmail, passwordHash },
    });

    // Categorias iniciais para o usuário já começar a lançar.
    await this.prisma.category.createMany({
      data: [
        { userId: user.id, name: 'Salário', kind: 'INCOME', color: '#0e7c5b', icon: 'briefcase' },
        { userId: user.id, name: 'Outras receitas', kind: 'INCOME', color: '#2f9e44', icon: 'plus' },
        { userId: user.id, name: 'Moradia', kind: 'EXPENSE', color: '#e8590c', icon: 'home' },
        { userId: user.id, name: 'Alimentação', kind: 'EXPENSE', color: '#d6336c', icon: 'cart' },
        { userId: user.id, name: 'Transporte', kind: 'EXPENSE', color: '#1971c2', icon: 'car' },
        { userId: user.id, name: 'Lazer', kind: 'EXPENSE', color: '#7048e8', icon: 'ticket' },
        { userId: user.id, name: 'Outras despesas', kind: 'EXPENSE', color: '#64748b', icon: 'tag' },
      ],
    });

    return this.issueTokens(this.toPublic(user));
  }

  async login(email: string, password: string): Promise<AuthResult> {
    const user = await this.prisma.user.findUnique({
      where: { email: email.trim().toLowerCase() },
    });
    if (!user || !(await bcrypt.compare(password, user.passwordHash))) {
      throw new UnauthorizedException('E-mail ou senha incorretos.');
    }
    return this.issueTokens(this.toPublic(user));
  }

  /** Rotaciona o refresh token: o antigo é revogado e um novo par é emitido. */
  async refresh(refreshToken: string): Promise<AuthResult> {
    const stored = await this.prisma.refreshToken.findUnique({
      where: { tokenHash: sha256(refreshToken) },
      include: { user: true },
    });
    if (!stored || stored.revokedAt || stored.expiresAt < new Date()) {
      throw new UnauthorizedException('Sessão expirada. Faça login novamente.');
    }
    await this.prisma.refreshToken.update({
      where: { id: stored.id },
      data: { revokedAt: new Date() },
    });
    return this.issueTokens(this.toPublic(stored.user));
  }

  async logout(refreshToken: string): Promise<{ ok: true }> {
    await this.prisma.refreshToken.updateMany({
      where: { tokenHash: sha256(refreshToken), revokedAt: null },
      data: { revokedAt: new Date() },
    });
    return { ok: true };
  }

  async me(userId: string): Promise<PublicUser> {
    const user = await this.prisma.user.findUnique({ where: { id: userId } });
    if (!user) throw new UnauthorizedException('Usuário não encontrado.');
    return this.toPublic(user);
  }

  verifyAccessToken(token: string): { id: string; email: string; role: 'USER' | 'ADMIN' } {
    try {
      const payload = jwt.verify(token, this.jwtSecret()) as {
        sub: string;
        email: string;
        role: 'USER' | 'ADMIN';
      };
      return { id: payload.sub, email: payload.email, role: payload.role };
    } catch {
      throw new UnauthorizedException('Token inválido ou expirado.');
    }
  }
}
