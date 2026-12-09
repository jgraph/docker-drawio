package com.drawio.docker;

import java.io.IOException;

import javax.servlet.Filter;
import javax.servlet.FilterChain;
import javax.servlet.ServletException;
import javax.servlet.ServletRequest;
import javax.servlet.ServletResponse;
import javax.servlet.http.HttpServletResponse;

/**
 * Lets any site read the files it is mapped to (the web.xml of the draw.io webapp, see the
 * Dockerfile) by sending Access-Control-Allow-Origin: * with every response, as draw.io's own
 * servers do for their static files. Tomcat's CorsFilter sends it only to requests with an Origin header and then
 * no Vary: Origin, so a browser or proxy cache could keep a copy without it from the editor's
 * own requests and give that to an embed on another site, which the browser then blocks.
 * Never with Access-Control-Allow-Credentials, so no site reads anything with the cookies of
 * this server.
 */
public class AllowAnyOriginFilter implements Filter
{
	@Override
	public void doFilter(ServletRequest request, ServletResponse response, FilterChain chain)
		throws IOException, ServletException
	{
		if (response instanceof HttpServletResponse)
		{
			((HttpServletResponse) response).setHeader("Access-Control-Allow-Origin", "*");
		}

		chain.doFilter(request, response);
	}
}
