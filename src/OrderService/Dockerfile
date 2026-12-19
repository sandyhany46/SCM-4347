FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src
COPY src/InventoryService/Protos/ src/InventoryService/Protos/
COPY src/OrderService/ src/OrderService/
RUN dotnet publish src/OrderService/OrderService.csproj -c Release -o /app

FROM mcr.microsoft.com/dotnet/aspnet:10.0
WORKDIR /app
COPY --from=build /app .
ENV ORDER_PORT=5001
EXPOSE 5001
ENTRYPOINT ["dotnet", "OrderService.dll"]
