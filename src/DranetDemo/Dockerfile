FROM mcr.microsoft.com/dotnet/sdk:10.0.403 AS build
WORKDIR /source
COPY src/DranetDemo/DranetDemo.csproj src/DranetDemo/
RUN dotnet restore src/DranetDemo/DranetDemo.csproj
COPY src/DranetDemo/ src/DranetDemo/
RUN dotnet publish src/DranetDemo/DranetDemo.csproj -c Release --no-restore -o /app/publish /p:UseAppHost=false

FROM mcr.microsoft.com/dotnet/runtime:10.0.14 AS application
WORKDIR /app
COPY --from=build /app/publish .
USER $APP_UID
ENTRYPOINT ["dotnet", "DranetDemo.dll"]
